#!/bin/bash
# dev-flow/codex/review.sh のテスト
#   codex は DEV_FLOW_CODEX_BIN で tests/codex/fake-codex に差し替えるので、LLM もネットワークも使わない。
#
# 使い方: bash tests/codex/run.sh
set -u

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
REVIEW="$ROOT/dev-flow/codex/review.sh"

PASS=0
FAIL=0
ok()   { PASS=$((PASS + 1)); printf '  \033[32mok\033[0m   %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf '  \033[31mFAIL\033[0m %s\n         %s\n' "$1" "${2:-}"; }
assert_eq() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected: $3 / got: $2"; }
assert_contains() {
  case "$2" in *"$3"*) ok "$1" ;; *) fail "$1" "expected to contain: $3 / got: $(printf '%s' "$2" | head -c 300)" ;; esac
}

WORK="$(mktemp -d "${TMPDIR:-/tmp}/dev-flow-codex-test.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
export TMPDIR="$WORK/tmp"; mkdir -p "$TMPDIR"

# codex はスタブに差し替える（実機の codex の状態に左右されない）
export DEV_FLOW_CODEX_BIN="$ROOT/tests/codex/fake-codex"
export FAKE_CODEX_ARGS="$WORK/args"
unset DEV_FLOW_CODEX DEV_FLOW_CODEX_MODEL DEV_FLOW_CODEX_EFFORT

new_repo() {
  local dir="$WORK/$1"
  mkdir -p "$dir" && git -C "$dir" init -q
  printf 'original\n' > "$dir/a.txt"
  git -C "$dir" add a.txt
  git -C "$dir" -c user.email=t@example.com -c user.name=t commit -qm init
  printf '%s\n' "$dir"
}

echo "== available"
out="$(DEV_FLOW_CODEX=off "$REVIEW" available)"; assert_eq "DEV_FLOW_CODEX=off なら 3" "$?" 3
assert_contains "off の理由を出す" "$out" "DEV_FLOW_CODEX=off"
out="$(FAKE_CODEX_LOGIN=1 "$REVIEW" available)"; assert_eq "未ログインなら 3" "$?" 3
assert_contains "未ログインの理由を出す" "$out" "ログインしていない"
out="$("$REVIEW" available)"; assert_eq "ログイン済みなら 0" "$?" 0
out="$(DEV_FLOW_CODEX_BIN="$WORK/no-such-codex" "$REVIEW" available)"; assert_eq "codex が無ければ 3" "$?" 3
assert_contains "codex が無い理由を出す" "$out" "見つからない"

echo "== impl: 正常終了と worktree の後始末"
repo="$(new_repo impl)"
printf 'dirty before\n' > "$repo/pre.txt"           # 開始前から汚れているファイル（触らない）
printf 'prompt body\n' > "$WORK/prompt.md"
export FAKE_CODEX_ACTION='echo mutated > a.txt; echo junk > junk.txt; echo changed >> pre.txt'
export FAKE_CODEX_REPLY='{"reviewer":"dev-app-group-1","status":"approved","findings":[{"severity":"major","rule":"maint/dup","file":"a.txt","line":1,"problem":"p","fix":"f"}],"checked_rules":[],"uncertainty_verdicts":[]}'
job="$(FAKE_CODEX_MODEL=gpt-test-1 "$REVIEW" start impl "$repo" "$WORK/prompt.md" "$WORK/out/impl.json")"; assert_eq "start は 0" "$?" 0
out="$("$REVIEW" wait "$job" 30)"; assert_eq "wait は 0" "$?" 0
assert_contains "完了行を出す" "$out" "done: status=changes_requested"
assert_eq "major があれば changes_requested に直す" "$(jq -r .status "$WORK/out/impl.json")" "changes_requested"
assert_eq "engine を記録する" "$(jq -r .engine "$WORK/out/impl.json")" "codex"
assert_eq "ログから実際のモデルを記録する" "$(jq -r .model "$WORK/out/impl.json")" "gpt-test-1"
assert_eq "戻したファイルを記録する" "$(jq -c '.restored_files | sort' "$WORK/out/impl.json")" '["a.txt","junk.txt"]'
assert_eq "壊された追跡ファイルを戻す" "$(cat "$repo/a.txt")" "original"
[ ! -e "$repo/junk.txt" ] && ok "新しく作られたファイルを消す" || fail "新しく作られたファイルを消す"
assert_eq "開始前から汚れていたファイルには触らない" "$(cat "$repo/pre.txt")" "$(printf 'dirty before\nchanged')"
args="$(cat "$FAKE_CODEX_ARGS")"
assert_contains "impl は workspace-write" "$args" "-s workspace-write"
assert_contains "impl はネットワークを許可" "$args" "sandbox_workspace_write.network_access=true"
assert_contains "出力スキーマを渡す" "$args" "schema-impl-review.json"
for schema in impl mutants; do
  assert_eq "$schema のスキーマは verified_by_execution を必須にする（strict）" \
    "$(jq -c '.properties.findings.items | [(.required | index("verified_by_execution") != null), .properties.verified_by_execution.type]' "$ROOT/dev-flow/codex/schema-$schema-review.json")" '[true,"boolean"]'
done
assert_contains "既定の推論の強さは high" "$args" 'model_reasoning_effort="high"'
assert_contains "前置きをプロンプトの先頭に付ける" "$(head -n 1 "$WORK/args.stdin")" "Codex で動くときの読み替え"
assert_contains "レビュアープロンプトを続ける" "$(cat "$WORK/args.stdin")" "prompt body"
out2="$("$REVIEW" wait "$job")"; assert_eq "完了後の wait は同じ結果を返す" "$out2" "$out"

echo "== mutants: 生き残った変異の仕分け"
repo="$(new_repo mutants)"
export FAKE_CODEX_ACTION='echo mutated > a.txt'
export FAKE_CODEX_REPLY='{"reviewer":"mutants-app-group-1","status":"approved","findings":[{"severity":"major","rule":"test/tc-coverage","file":"t.py","line":3,"problem":"p","fix":"f"}],"mutant_verdicts":[{"file":"a.py","line":1,"operator":"cmp-ge","verdict":"spec","reason":"r","verified":true,"needs_human":false}]}'
job="$("$REVIEW" start mutants "$repo" "$WORK/prompt.md" "$WORK/out/mutants.json")"; assert_eq "mutants の start は 0" "$?" 0
out="$("$REVIEW" wait "$job" 30)"; assert_eq "mutants の wait は 0" "$?" 0
args="$(cat "$FAKE_CODEX_ARGS")"
assert_contains "mutants は仕分けのスキーマを渡す" "$args" "schema-mutants-review.json"
assert_contains "mutants は workspace-write（変異の再現でファイルを一時的に書く）" "$args" "-s workspace-write"
assert_contains "mutants も impl の前置きを使う" "$(head -n 1 "$WORK/args.stdin")" "Codex で動くときの読み替え"
assert_eq "major があれば changes_requested に直す" "$(jq -r .status "$WORK/out/mutants.json")" "changes_requested"
assert_eq "判定をそのまま残す" "$(jq -r '.mutant_verdicts[0].verdict' "$WORK/out/mutants.json")" "spec"
assert_eq "壊されたファイルを戻す" "$(cat "$repo/a.txt")" "original"
unset FAKE_CODEX_ACTION

echo "== spec: read-only・後始末しない"
repo="$(new_repo spec)"
unset FAKE_CODEX_ACTION
export FAKE_CODEX_REPLY='{"reviewer":"test-spec-reviewer","target":"doc/test-spec/x.md","status":"changes_requested","issues":[{"location":"TC-001","problem":"p","fix":"f"}]}'
job="$(DEV_FLOW_CODEX_MODEL=gpt-test DEV_FLOW_CODEX_EFFORT= "$REVIEW" start spec "$repo" "$WORK/prompt.md" "$WORK/out/spec.json")"
out="$("$REVIEW" wait "$job" 30)"; assert_eq "wait は 0" "$?" 0
assert_contains "指摘の件数を出す" "$out" "指摘=1 件"
assert_eq "issues をそのまま残す" "$(jq -r '.issues[0].location' "$WORK/out/spec.json")" "TC-001"
assert_eq "ログにモデルが無ければ model を書かない" "$(jq 'has("model")' "$WORK/out/spec.json")" "false"
args="$(cat "$FAKE_CODEX_ARGS")"
assert_contains "spec は read-only" "$args" "-s read-only"
assert_contains "モデルを指定できる" "$args" "-m gpt-test"
case "$args" in *model_reasoning_effort*) fail "EFFORT が空なら渡さない" ;; *) ok "EFFORT が空なら渡さない" ;; esac

echo "== whole: 全体レビューの読み手（read-only・判定を足さない・後始末しない）"
repo="$(new_repo whole)"
export FAKE_CODEX_ACTION='printf "left\n" > left-by-reader.txt'   # read-only の想定だが、残っても消さない（自分の作業ファイルを守る）
export FAKE_CODEX_REPLY='{"chunk":2,"files_read":3,"lines_read":120,"summary":"s","findings":[{"severity":"critical","category":"bug","file":"app/a.py","line":3,"problem":"p","scenario":"s","confidence":"high","verified":false,"verification":""}],"design_notes":[],"inventory":{"http":[],"retry":[],"deadline":[],"escape":[],"config":[],"client":[],"clock":[]}}'
job="$("$REVIEW" start whole "$repo" "$WORK/prompt.md" "$WORK/out/whole.json")"; assert_eq "whole の start は 0" "$?" 0
out="$("$REVIEW" wait "$job" 30)"; assert_eq "whole の wait は 0" "$?" 0
assert_contains "指摘の件数を出す（status は -）" "$out" "status=- 指摘=1 件"
assert_eq "status を足さない" "$(jq 'has("status")' "$WORK/out/whole.json")" "false"
assert_eq "engine を書く" "$(jq -r .engine "$WORK/out/whole.json")" "codex"
assert_eq "棚卸しをそのまま残す" "$(jq -c '.inventory | keys | length' "$WORK/out/whole.json")" "7"
assert_eq "作業ツリーを戻さない" "$(cat "$repo/left-by-reader.txt" 2>/dev/null)" "left"
args="$(cat "$FAKE_CODEX_ARGS")"
assert_contains "whole は read-only" "$args" "-s read-only"
assert_contains "whole のスキーマを渡す" "$args" "schema-whole-review.json"
case "$args" in *network_access*) fail "whole はネットワークを開けない" ;; *) ok "whole はネットワークを開けない" ;; esac
assert_contains "whole の前置きを付ける" "$(cat "$FAKE_CODEX_ARGS.stdin")" "全体レビューの読み手"
unset FAKE_CODEX_ACTION
export FAKE_CODEX_REPLY='{"chunk":1,"status":"approved"}'
job="$("$REVIEW" start whole "$repo" "$WORK/prompt.md" "$WORK/out/whole-bad.json")"
out="$("$REVIEW" wait "$job" 30)"; assert_eq "findings が無ければ 4" "$?" 4
assert_contains "理由を出す" "$out" "揃っていない"
export FAKE_CODEX_REPLY='{"findings":[]}'
job="$("$REVIEW" start whole "$repo" "$WORK/prompt.md" "$WORK/out/whole-bad2.json")"
out="$("$REVIEW" wait "$job" 30)"; assert_eq "findings だけで chunk・読んだ量・棚卸しが無ければ 4" "$?" 4
export FAKE_CODEX_REPLY='{"chunk":1.5,"files_read":1,"lines_read":1,"summary":"s","findings":[],"design_notes":[],"inventory":{}}'
job="$("$REVIEW" start whole "$repo" "$WORK/prompt.md" "$WORK/out/whole-bad3.json")"
out="$("$REVIEW" wait "$job" 30)"; assert_eq "chunk が整数でない・棚卸しの分類が無ければ 4" "$?" 4

echo "== 失敗"
export FAKE_CODEX_REPLY='{"reviewer":"x","status":"approved","findings":[],"checked_rules":[],"uncertainty_verdicts":[]}'
job="$(FAKE_CODEX_EXIT=1 "$REVIEW" start impl "$repo" "$WORK/prompt.md" "$WORK/out/fail.json")"
out="$("$REVIEW" wait "$job" 30)"; assert_eq "codex exec が失敗したら 4" "$?" 4
assert_contains "失敗の理由を出す" "$out" "exit 1"

export FAKE_CODEX_REPLY='これは JSON ではない'
job="$("$REVIEW" start impl "$repo" "$WORK/prompt.md" "$WORK/out/bad.json")"
out="$("$REVIEW" wait "$job" 30)"; assert_eq "最終回答が JSON でなければ 4" "$?" 4
[ ! -e "$WORK/out/bad.json" ] && ok "失敗したら出力を書かない" || fail "失敗したら出力を書かない"

out="$("$REVIEW" start impl "$WORK/no-such-dir" "$WORK/prompt.md" "$WORK/out/x.json")"; assert_eq "cwd が無ければ 4" "$?" 4
out="$(FAKE_CODEX_LOGIN=1 "$REVIEW" start impl "$repo" "$WORK/prompt.md" "$WORK/out/x.json")"; assert_eq "未ログインなら start も 4" "$?" 4

echo "== まだ動いている"
export FAKE_CODEX_REPLY='{"reviewer":"x","status":"approved","findings":[],"checked_rules":[],"uncertainty_verdicts":[]}'
job="$(FAKE_CODEX_SLEEP=3 "$REVIEW" start impl "$repo" "$WORK/prompt.md" "$WORK/out/slow.json")"
out="$("$REVIEW" wait "$job" 0)"; assert_eq "待ち時間を超えたら 124" "$?" 124
assert_contains "もう一度 wait するよう出す" "$out" "もう一度 wait"
out="$("$REVIEW" wait "$job" 30)"; assert_eq "終われば 0" "$?" 0
assert_eq "approved のまま" "$(jq -r .status "$WORK/out/slow.json")" "approved"

echo
echo "passed: $PASS / failed: $FAIL"
[ "$FAIL" -eq 0 ]
