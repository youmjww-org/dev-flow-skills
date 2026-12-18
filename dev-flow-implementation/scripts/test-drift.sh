#!/bin/bash
# solo プロファイルで「テストを先にコミットし、実装に合わせて後から書き換えていないか」を洗い出す。
# 手順は dev-flow-implementation/reference/solo.md「テストを先に書く」。
#
#   test-drift.sh <DIFF_BASE> [HEAD]
#
# DIFF_BASE..HEAD のコミットを古い順に見て、最初の `Implements:` フッター付きコミットより後で
#   - テストコードの行を消した・書き換えた（削除行がある）コミット
#   - テスト定義書（doc/test-spec/）を変えたコミット
# を 1 行ずつ出す。新しいテストの追加（削除行なし）は出さない。
#
# 出力:
#   DRIFT <短いハッシュ> <ファイル> -<削除行数> <件名>
#   summary: drift <件数>
# 判定はしない（レビュアーとオーケストレーターが理由を確かめる）。終了コードは 0、使い方の誤りだけ 2。
set -u
source "$(dirname "$0")/../../dev-flow/hooks/lib.sh" </dev/null

[ $# -ge 1 ] || { sed -n '2,16p' "$0" >&2; exit 2; }
BASE="$1"; HEAD_REF="${2:-HEAD}"
git rev-parse --verify -q "$BASE^{commit}" >/dev/null || { echo "コミットが見つからない: $BASE" >&2; exit 2; }

N=0; SEEN_IMPL=false
while read -r sha; do
  [ -n "$sha" ] || continue
  if [ "$SEEN_IMPL" = true ]; then
    subject="$(git log -1 --format=%s "$sha")"
    while IFS=$'\t' read -r add del path; do
      [ -n "${path:-}" ] || continue
      is_test_file "$path" || continue
      case "$path" in
        doc/test-spec/*|*/doc/test-spec/*) ;;
        *) [ "$del" = "-" ] || [ "${del:-0}" -gt 0 ] || continue ;;
      esac
      echo "DRIFT ${sha:0:9} $path -$del $subject"
      N=$((N + 1))
    done < <(git show --numstat --format= "$sha")
  fi
  if git log -1 --format=%B "$sha" | grep -qE '^Implements:'; then SEEN_IMPL=true; fi
done < <(git rev-list --reverse "$BASE..$HEAD_REF")

echo "summary: drift $N"
