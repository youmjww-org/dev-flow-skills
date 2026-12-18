#!/bin/bash
# solo プロファイルの区切りの後片付けをまとめて行う（hook ではなく、オーケストレーターが Bash から呼ぶ）。
# 手順は dev-flow-implementation/reference/solo.md「区切りのマージ後」。
#
#   mark-segment-done.sh <K> <タスクID,...> [PR番号...] [--no-commit]
#     例: mark-segment-done.sh 2 T-04,T-05,T-06 31
#
#   1. doc/process/task_checklist.md の「- [ ] T-04 …」の行を - [x] に
#   2. doc/process/state.json の implementation_progress を更新
#        completed_segments に seg-K を追加 / pr_numbers.seg-K に PR 番号 / last_task に最後のタスク ID /
#        segment を K+1 に / 区切りの途中のフィールド（segment_branch・diff_base・segment_tasks・task_start）を消す
#   3. group-ledger.py --segment でレビュー結果・完了 JSON の要点を doc/process/metrics/review-ledger.jsonl に追記
#      （失敗しても止めない。警告だけ出す）
#   4. 上記のファイルだけを 1 コミット（--no-commit で抑止。ほかにステージ済みの変更があっても混ぜない）
#
# 冪等: seg-K がコミット済みの state.json（HEAD）の completed_segments にあれば何も変えずに 0 で終わる。
#       作業ツリーの state.json にだけあれば（前回のコミットが失敗した）、コミットだけをやり直す。
# 照合: K は state.json の segment（今の区切り）と一致し、segment_tasks があればタスクはその中にあること。
# 1 と 2 は両方の新しい中身を作ってから置き換える（片方だけ更新された状態を残さない）。
# プロジェクトルートは CLAUDE_PROJECT_DIR かカレント。
set -u
source "$(dirname "$0")/lib.sh" </dev/null

usage() { sed -n '2,18p' "$0" >&2; exit 2; }
[ $# -ge 2 ] || usage
K="$1"; TASKS_CSV="$2"; shift 2
case "$K" in ''|*[!0-9]*) echo "区切りの番号は整数で指定してください: $K" >&2; exit 2 ;; esac
COMMIT=true; PRS=()
for a in "$@"; do
  case "$a" in
    --no-commit) COMMIT=false ;;
    ''|*[!0-9]*) echo "PR 番号は整数で指定してください: $a" >&2; exit 2 ;;
    *) PRS+=("$a") ;;
  esac
done
command -v python3 >/dev/null 2>&1 || { echo "python3 が必要です" >&2; exit 2; }
command -v jq >/dev/null 2>&1 || { echo "jq が必要です" >&2; exit 2; }

CHECKLIST="$PROJECT_DIR/doc/process/task_checklist.md"
[ -f "$CHECKLIST" ] || { echo "$CHECKLIST がありません" >&2; exit 1; }
[ -f "$STATE" ] || { echo "$STATE がありません" >&2; exit 1; }
state_valid || { echo "state.json が不正な JSON です" >&2; exit 1; }

HAS_SEG='(.implementation_progress.completed_segments // []) | index($s) != null'
DONE_IN_TREE="$(jq -r --arg s "seg-$K" "$HAS_SEG" "$STATE")"
DONE_IN_HEAD="$(cd "$PROJECT_DIR" && git show HEAD:doc/process/state.json 2>/dev/null | jq -r --arg s "seg-$K" "$HAS_SEG" 2>/dev/null)"
SKIP_UPDATE=false
if [ "$DONE_IN_TREE" = true ]; then
  if [ "$DONE_IN_HEAD" = true ] || [ "$COMMIT" = false ]; then
    echo "区切り $K は完了済み（何も変更しません）"
    exit 0
  fi
  SKIP_UPDATE=true   # 前回は更新まで済んでコミットで失敗した。コミットだけやり直す
fi
PROFILE="$(state_get '.profile')"
[ "$PROFILE" = solo ] || { echo "state.json の profile が solo ではありません（${PROFILE:-未設定}）。グループの完了は mark-group-done.sh を使ってください" >&2; exit 1; }
if [ "$SKIP_UPDATE" = false ]; then
  CUR_SEG="$(state_get '.implementation_progress.segment // empty')"
  if [ -n "$CUR_SEG" ] && [ "$CUR_SEG" != "$K" ]; then
    echo "区切り $K は今の区切り（segment=${CUR_SEG}）と違います。state.json の segment を確かめてください" >&2; exit 1
  fi
  NOT_IN_SEG="$(jq -r --arg csv "$TASKS_CSV" '
    (.implementation_progress.segment_tasks // null) as $st
    | if $st == null then "" else ($csv | split(",") | map(select(. != "" and (. as $t | $st | index($t) | not))) | join(",")) end' "$STATE")"
  if [ -n "$NOT_IN_SEG" ]; then
    echo "segment_tasks に無いタスク: ${NOT_IN_SEG}（この区切りで実装したタスクだけを渡してください）" >&2; exit 1
  fi
fi

WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
CHANGED=0; LAST_TASK="${TASKS_CSV##*,}"
if [ "$SKIP_UPDATE" = false ]; then

# ---- 1: チェックリスト（新しい中身を作るだけ） ----
OUT="$(python3 - "$CHECKLIST" "$TASKS_CSV" "$WORK/checklist" <<'PY'
import re, sys
path, csv, out = sys.argv[1], sys.argv[2], sys.argv[3]
ids = [t.strip() for t in csv.split(",") if t.strip()]
bad = [t for t in ids if not re.fullmatch(r"T-\d+", t)]
if not ids or bad:
    sys.exit(f"タスク ID は T-01 のように書き、カンマで区切ってください: {csv}")
lines = open(path, encoding="utf-8").read().split("\n")
found, changed = set(), 0
for i, l in enumerate(lines):
    m = re.match(r"^(\s*- \[)( |x)(\] )(T-\d+)(\b.*)$", l)
    if not m or m.group(4) not in ids:
        continue
    found.add(m.group(4))
    if m.group(2) == " ":
        lines[i] = f"{m.group(1)}x{m.group(3)}{m.group(4)}{m.group(5)}"
        changed += 1
missing = [t for t in ids if t not in found]
if missing:
    sys.exit(f"チェックリストに無いタスク ID: {', '.join(missing)}")
open(out, "w", encoding="utf-8").write("\n".join(lines))
print(f"{changed} {ids[-1]}")
PY
)" || { echo "$OUT" >&2; exit 1; }
CHANGED="${OUT%% *}"; LAST_TASK="${OUT##* }"

# ---- 2: state.json（新しい中身を作るだけ） ----
PR_JSON="$(printf '%s\n' "${PRS[@]:-}" | sed '/^$/d' | jq -sc 'map(tonumber)')"
jq --arg s "seg-$K" --argjson k "$K" --arg last "$LAST_TASK" --argjson prs "$PR_JSON" '
  .implementation_progress = (.implementation_progress // {})
  | .implementation_progress.completed_segments = ((.implementation_progress.completed_segments // []) + [$s] | unique)
  | .implementation_progress.last_task = $last
  | (if (.implementation_progress.segment // $k) <= $k
     then .implementation_progress.segment = $k + 1
          | del(.implementation_progress.segment_branch, .implementation_progress.diff_base,
                .implementation_progress.segment_tasks, .implementation_progress.task_start)
     else . end)
  | if ($prs | length) > 0 then .implementation_progress.pr_numbers[$s] = $prs else . end
' "$STATE" > "$WORK/state" || { echo "state.json の更新内容を作れませんでした" >&2; exit 1; }

# ---- 1, 2 を置き換える（state.json を後にする。途中で失敗しても、再実行で完了済みと誤判定しない） ----
cp "$WORK/checklist" "$CHECKLIST" && cp "$WORK/state" "$STATE" \
  || { echo "チェックリスト・state.json の書き込みに失敗（git diff で確かめ、同じ引数で再実行してください）" >&2; exit 1; }
log_flow "event=segment_done segment=seg-$K last_task=$LAST_TASK checklist_updated=$CHANGED${PRS:+ prs=$(IFS=,; echo "${PRS[*]}")}"
fi

# ---- 3: 台帳（警告は成功したときも見せる） ----
if python3 "$(dirname "$0")/group-ledger.py" "$K" --segment --root "$PROJECT_DIR" >/dev/null 2>"$WORK/ledger.err"; then
  [ -s "$WORK/ledger.err" ] && echo "警告（台帳）: $(cat "$WORK/ledger.err")" >&2
else
  echo "警告: 台帳に追記できませんでした（区切りの完了処理は続けます）: $(cat "$WORK/ledger.err")" >&2
fi
LEDGER_FILE="doc/process/metrics/review-ledger.jsonl"

# ---- 4: コミット（このスクリプトが書いたファイルだけ） ----
if [ "$COMMIT" = true ]; then
  FILES=(doc/process/task_checklist.md doc/process/state.json)
  [ -f "$PROJECT_DIR/$LEDGER_FILE" ] && FILES+=("$LEDGER_FILE")
  (cd "$PROJECT_DIR" && git add -- "${FILES[@]}" \
    && git commit -q -m "chore: 区切り $K 完了（$TASKS_CSV${PRS:+、PR #$(IFS='#'; echo "${PRS[*]}" | sed 's/#/, #/g')}）" -- "${FILES[@]}" ) \
    || { echo "コミットに失敗" >&2; exit 1; }
fi

echo "区切り $K 完了: チェックリスト ${CHANGED} 行更新（最後のタスク ${LAST_TASK}）、state.json 更新${PRS:+、PR ${PRS[*]}}$( [ "$COMMIT" = true ] && echo '、コミット済み')"
