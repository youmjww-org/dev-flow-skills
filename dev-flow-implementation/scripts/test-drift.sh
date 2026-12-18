#!/bin/bash
# solo プロファイルで「テストを先にコミットし、実装に合わせて後から書き換えていないか」を洗い出す。
# 手順は dev-flow-implementation/reference/solo.md「テストを先に書く」「区切りを仕上げる」。
#
#   test-drift.sh <DIFF_BASE> [HEAD]
#
# DIFF_BASE..HEAD のコミットを古い順に見て、次を 1 行ずつ出す。
#   DRIFT  最初の `Implements:` フッター付きコミット（そのコミット自身を含む）以降で、
#          テストコードの行を消した・書き換えた（削除行がある）コミット。新しいテストの追加（削除行なし）は出さない
#   SPEC   テスト定義書（doc/test-spec/）を変えたコミット（範囲のどこでも）
#   ORDER  `Task: T-NN` フッターで、同じタスクの `Tests:` だけのコミットが `Implements:` のコミットより後にある
#   MIXED  `Tests:` だけのコミット（テストを先に書くコミット）に、テスト以外のファイルが入っている
#
# 出力:
#   <種類> <短いハッシュ> <ファイル または タスク> <補足> <件名>
#   summary: drift <DRIFT+SPEC の件数> order <ORDER+MIXED の件数>
# 判定はしない（レビュアーとオーケストレーターが理由を確かめる）。追記だけでテストを無効にする書き換え
# （assert の前の return など）は削除行が無いので出ない。それはレビュアーが差分で見る。
# 終了コード: 0 = 走査できた / 2 = 使い方の誤り・コミットが無い・履歴を読めない
set -u
source "$(dirname "$0")/../../dev-flow/hooks/lib.sh" </dev/null

die() { echo "test-drift: $*" >&2; exit 2; }
[ $# -ge 1 ] || { sed -n '2,22p' "$0" >&2; exit 2; }
BASE="$(git rev-parse --verify -q "$1^{commit}")" || die "コミットが見つからない: $1"
HEAD_SHA="$(git rev-parse --verify -q "${2:-HEAD}^{commit}")" || die "コミットが見つからない: ${2:-HEAD}"
git merge-base --is-ancestor "$BASE" "$HEAD_SHA" || die "$1 は ${2:-HEAD} の祖先ではない"
COMMITS="$(git rev-list --reverse "$BASE..$HEAD_SHA")" || die "履歴を読めない: $1..${2:-HEAD}"

GIT=(git -c core.quotePath=false)
DRIFT=0; ORDER=0; SEEN_IMPL=false
IMPL_SEEN=" "   # 実装のコミットを見たタスク ID（macOS の bash 3.2 でも動くよう連想配列は使わない）

while read -r sha; do
  [ -n "$sha" ] || continue
  body="$(git log -1 --format=%B "$sha")" || die "コミットを読めない: $sha"
  subject="$(git log -1 --format=%s "$sha")"
  is_impl=false; is_tests=false
  printf '%s\n' "$body" | grep -qE '^Implements:' && is_impl=true
  printf '%s\n' "$body" | grep -qE '^Tests:' && is_tests=true
  task="$(printf '%s\n' "$body" | sed -n 's/^Task:[[:space:]]*\(T-[0-9][0-9]*\).*/\1/p' | head -n 1)"
  [ "$is_impl" = true ] && SEEN_IMPL=true

  numstat="$("${GIT[@]}" show --numstat --no-renames --format= "$sha")" || die "差分を読めない: $sha"
  while IFS=$'\t' read -r add del path; do
    [ -n "${path:-}" ] || continue
    case "$path" in
      doc/test-spec/*|*/doc/test-spec/*)
        echo "SPEC ${sha:0:9} $path -$del $subject"; DRIFT=$((DRIFT + 1)); continue ;;
    esac
    if is_test_file "$path"; then
      if [ "$SEEN_IMPL" = true ] && { [ "$del" = "-" ] || [ "${del:-0}" -gt 0 ]; }; then
        echo "DRIFT ${sha:0:9} $path -$del $subject"; DRIFT=$((DRIFT + 1))
      fi
    elif [ "$is_tests" = true ] && [ "$is_impl" = false ]; then
      echo "MIXED ${sha:0:9} ${task:--} テストのコミットにテスト以外のファイル: $path"; ORDER=$((ORDER + 1))
    fi
  done <<< "$numstat"

  if [ -n "$task" ]; then
    if [ "$is_impl" = true ]; then
      IMPL_SEEN="$IMPL_SEEN$task "
    elif [ "$is_tests" = true ] && case "$IMPL_SEEN" in *" $task "*) true ;; *) false ;; esac; then
      echo "ORDER ${sha:0:9} $task テストのコミットが実装のコミットより後 $subject"; ORDER=$((ORDER + 1))
    fi
  fi
done <<< "$COMMITS"

echo "summary: drift $DRIFT order $ORDER"
