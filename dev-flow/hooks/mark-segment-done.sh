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
#        segment を K+1 に / segment_branch を消す
#   3. group-ledger.py --segment でレビュー結果・完了 JSON の要点を doc/process/metrics/review-ledger.jsonl に追記
#      （失敗しても止めない。警告だけ出す）
#   4. 上記のファイルを 1 コミット（--no-commit で抑止）
#
# 冪等: 2 回実行しても結果は同じ。プロジェクトルートは CLAUDE_PROJECT_DIR かカレント。
set -u
source "$(dirname "$0")/lib.sh" </dev/null

usage() { sed -n '2,15p' "$0" >&2; exit 2; }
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

# ---- 1: チェックリスト ----
OUT="$(python3 - "$CHECKLIST" "$TASKS_CSV" <<'PY'
import re, sys
path, csv = sys.argv[1], sys.argv[2]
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
open(path, "w", encoding="utf-8").write("\n".join(lines))
print(f"{changed} {ids[-1]}")
PY
)" || { echo "$OUT" >&2; exit 1; }
CHANGED="${OUT%% *}"; LAST_TASK="${OUT##* }"

# ---- 2: state.json ----
PR_JSON="$(printf '%s\n' "${PRS[@]:-}" | sed '/^$/d' | jq -sc 'map(tonumber)')"
TMP="$(mktemp)"
jq --arg s "seg-$K" --argjson k "$K" --arg last "$LAST_TASK" --argjson prs "$PR_JSON" '
  .implementation_progress = (.implementation_progress // {})
  | .implementation_progress.completed_segments = ((.implementation_progress.completed_segments // []) + [$s] | unique)
  | .implementation_progress.last_task = $last
  | .implementation_progress.segment = ([(.implementation_progress.segment // 0), $k + 1] | max)
  | del(.implementation_progress.segment_branch)
  | if ($prs | length) > 0 then .implementation_progress.pr_numbers[$s] = $prs else . end
' "$STATE" > "$TMP" && mv "$TMP" "$STATE" || { rm -f "$TMP"; echo "state.json の更新に失敗" >&2; exit 1; }

log_flow "event=segment_done segment=seg-$K last_task=$LAST_TASK checklist_updated=$CHANGED${PRS:+ prs=$(IFS=,; echo "${PRS[*]}")}"

# ---- 3: 台帳 ----
if python3 "$(dirname "$0")/group-ledger.py" "$K" --segment --root "$PROJECT_DIR" >/dev/null 2>"$TMP.err"; then :; else
  echo "警告: 台帳に追記できませんでした（区切りの完了処理は続けます）: $(cat "$TMP.err")" >&2
fi
rm -f "$TMP.err"
LEDGER_FILE="doc/process/metrics/review-ledger.jsonl"

# ---- 4: コミット ----
if [ "$COMMIT" = true ]; then
  (cd "$PROJECT_DIR" && { [ ! -f "$LEDGER_FILE" ] || git add "$LEDGER_FILE"; } \
    && git add doc/process/task_checklist.md doc/process/state.json \
    && git commit -q -m "chore: 区切り $K 完了（$TASKS_CSV${PRS:+、PR #$(IFS='#'; echo "${PRS[*]}" | sed 's/#/, #/g')}）" ) \
    || { echo "コミットに失敗（変更が無い可能性）" >&2; exit 1; }
fi

echo "区切り $K 完了: チェックリスト ${CHANGED} 行更新（最後のタスク ${LAST_TASK}）、state.json 更新${PRS:+、PR ${PRS[*]}}$( [ "$COMMIT" = true ] && echo '、コミット済み')"
