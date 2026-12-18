# solo プロファイルの implementation（1 つのエージェントで上から順に作る）

`state.json.profile == "solo"` のとき、implementation は SKILL.md の「チーム種別と層」「事前準備」の STEP 0-a・0-c、「グループ実行ループ」、STEP A〜H の代わりにこのファイルに従う。STEP 0-b（ベースブランチの確認）、「全グループ完了後」の 2〜4、「エラーハンドリング」は SKILL.md のまま使う（「グループ」は「区切り」と読み替える）。

## 何が変わるか

| | quality / cost | solo |
|---|---|---|
| 作業の単位 | グループ（`depends_on` の DAG）を並列に | チェックリストのタスクを**上から順に** 1 つずつ |
| 書く人 | Dev / QA の implementer（グループごとに別 worktree） | オーケストレーター自身（メインの作業ディレクトリの 1 ブランチ） |
| Dev と QA の独立 | QA が実装を見ずにテストを書く | タスクごとに **TC の仕様テストを先にコミット**してから実装する。後から書き換えたテストは `test-drift.sh` で洗い出してレビュアーに見せる |
| 統合検証 | int worktree で Dev + QA を合わせる | 不要（同じブランチで常に統合されている） |
| PR | グループ・層・part ごとに 1 本以上 | **区切り**ごとに 1 本。区切りはエージェントが決める（下記） |
| レビュー | Dev / QA / 変異の仕分けを別々に、往復ごとに | 区切りごとに codex で 1 回（`prompts/reviewer-solo.md`）。修正ループは最大 3 回 |
| 起動するエージェント | implementer・レビュアーなど多数 | **無し**。codex が使えないときのレビュアー（`model="opus"`）だけが例外 |

`prompts/dev.md` と `prompts/qa.md` は、implementer に渡すプロンプトではなく**自分が守る手順**として読む（下の各手順で、どの番号を使うかを示す）。完了 JSON・`SendMessage`・最終回答の書き方など、サブエージェント向けの記述は読み飛ばす。

## チェックリストの形（consistency が作る）

solo の consistency は、グループと `depends_on` の代わりに、順序付きのフラットなタスクの一覧を作る（`dev-flow/reference/solo.md`「consistency」）。

```markdown
# タスクチェックリスト

## ステージ進捗

- [x] 1. requirements: 要件定義
- [x] 2. spec: 仕様書生成
- [x] 3. consistency: 整合性チェック・設計凍結
- [ ] 4. implementation: 実装（solo）
- [ ] 5. test: テスト実行
- [ ] 6. compliance: ドキュメント準拠チェック・完了

## 実装タスク（上から順に処理する）

- [ ] T-01 [App] プロジェクト基盤のセットアップと CI 設定
- [ ] T-02 [App] SC-01 を実装: `app/common/slack.py` の `post()` とユニットテスト（方針の値ごとに 1 ケース）
- [ ] T-03 [Infra] 添付ファイル用の S3 バケット（INFRA-003 / TC-010）
- [ ] T-04 [App] ブックマークの登録 API（REQ-001, API-001 / TC-001, TC-002, TC-003。SC-01 で通知）
- [ ] T-05 [App] 不変条件: 通知が 1 通も出ない経路が無い（TC-030, TC-031。T-02〜T-04 の後）

## 手動 QA タスク（自動化不可・デプロイ後確認等）
（あるときだけ）
```

- **ID と順序**: `T-NN` を上から連番で振る。依存するタスクより前に、依存されるタスクを置く（共通部品 → それを使う機能、インフラ → それが反映済みであることを前提にするアプリ、部品 → 不変条件の TC）
- **チーム**: 行ごとに `[App]` か `[Infra]` を付ける。両方にまたがる変更は 2 つのタスクに分け、`[Infra]` を先に置く
- **括弧の中**: `REQ / API / INFRA` の ID と、`/` の後ろにこのタスクで仕様テストにする `TC`。1 つの TC は 1 つのタスクにだけ書く。`status: modified` の TC は、挙動を変えるタスクに「既存テストの期待値を更新: {ファイル}（TC-NNN）」として入れる
- **粒度**: 1 タスクは「テストのコミット + 実装のコミット」で終わる大きさ（1〜2 時間）。グループの大きさの上限・QA の part 分け・E2E の Dev / QA 分担は無い（1 人で書くので分ける理由が無い）
- **区切りの印は付けない。** どこで PR にするかは implementation が決める
- `prompts/checklist-writer.md` の「CI 整備」「実バージョンの書き戻し」「スキャフォールド不要物の除去」「共通部品の台帳」「不変条件の TC」はそのまま守る（「グループ」は「タスク」、「基盤グループ」は「最初のタスク」と読む）

## 事前準備

1. **再開の判定**: `state.json.implementation_progress` があれば前回の続き。
   - `pr_numbers` にあり `completed_segments` に無い区切りの PR を `gh pr view <N> --json state` で確かめる。`MERGED` なら「区切りのマージ後」を、`OPEN` なら「マージ」を、`CLOSED` なら `pending_decisions.md` に積んで人間に聞く
   - `segment_branch` が残っていれば、そのブランチに戻って未完了のタスク（`last_task` より後で `[x]` でないもの）から続ける
   - 人間には確かめない（「区切り {K} から再開します」と 1 行伝える）
2. **初めての起動**: SKILL.md STEP 0-b でベースブランチを決め、次で初期化する

```json
{
  "implementation_progress": {
    "base_branch": "feature/xxx",
    "segment": 1,
    "completed_segments": [],
    "last_task": null,
    "pr_numbers": {},
    "parked_tasks": {}
  }
}
```

区切りの途中では `segment_branch`（`dev/seg-{K}`）と `diff_base` も持つ。`parked_tasks` は保留にしたタスクと `pending_decisions.md` の番号（`{"T-07": ["P-2"]}`）。state.json は Read してから Write / Edit で書く（`jq … > tmp && mv` は hook が拒否する）。

## 区切りのループ

```
while 未完了のタスクがある:
  区切りを始める（ブランチを切る）
  タスクを上から 1 つずつ: テストを先に書く → 実装する
    タスクを終えるたびに「ここで区切るか」を判断する
  区切りを仕上げる → レビュー → PR → マージ → 後片付け
  文脈が閾値を超えていたら、ここで止める
```

### 1. 区切りを始める

```bash
git switch {base_branch} && git pull --ff-only
git switch -c dev/seg-{K}
git rev-parse HEAD   # これを diff_base に書く
```

`implementation_progress.segment_branch` と `diff_base` を書く。

### 2. タスクを 1 つずつ処理する

チェックリストの上から、`[x]` でも保留でもない最初のタスクを取る。仕様は、タスクに書かれた ID と節番号を `grep -n` で探して必要な行だけ読む（仕様書・要件定義書を丸ごと Read しない。読んだ節は会話に残るので、同じ節を読み直さない）。

**a. 既存コードの確認（`mode = "incremental"`）**: `prompts/dev.md` の手順 0 と `prompts/qa.md` の手順 0 に従う。

**b. テストを先に書く（タスクに TC があるとき）**

1. TC を仕様テスト（Feature / 結合 / E2E）にする。書き方は `prompts/qa.md` の手順 1・2・2.5 と `reference/conventions/testing.md` に従う。**期待値はテスト定義書・API 仕様書の値だけから書く**（まだ実装が無いので、実装から写しようがない状態で書き切る）
2. lint と、そのテストだけを実行する。落ちる理由が「実装が無い」（未定義・404・未実装の例外）であることを確かめる。構文エラー・セットアップの誤りで落ちているなら直す
3. コミットする: `test({team}): TC-001〜TC-003 の仕様テスト` に `Tests: TC-001, TC-002, TC-003` のフッターを付ける

TC が無いタスク（共通部品・基盤・リファクタ）は b を飛ばし、c でユニットテストと一緒に書く。

**c. 実装する**

1. `prompts/dev.md` の手順 1（書く前に探す・共通部品を使う・規約）、2（ブロッカーチェック）、3（lint / 型検査 / テスト）、4（コミット）、4.5（設計判断の記録）に従う。ユニットテスト（分岐網羅）は実装と同じコミットに入れる
2. このタスクの仕様テストを含めて、**全テストが通る**ことを確かめる（出力は件数の行だけ読む: `| tail -n 5`）
3. コミットに `Implements: REQ-001, API-001` を付ける（`Tests:` はユニットテストの TC があるときだけ）

**d. テストを直したくなったとき**

- テストが落ちるのは、まず実装の誤りとして扱う。テストを実装に合わせない
- テストがテスト定義書を読み違えていた（タイプミス・セットアップの誤り・TC と違う入力）ときだけテストを直す。**別のコミット**にし、件名を `test: TC-NNN のテストの誤りを直す（テスト定義書どおり）` とし、理由を区切りの完了 JSON の `test_drift` に書く
- テスト定義書そのものが誤っている・曖昧なときは、テスト定義書もテストも変えない。`doc/process/doc_issues.md` に記録し（`reference/doc-issues.md`）、仮の解釈を `pending_decisions.md` に積んで進める

**e. 人間の判断が要るとき**: SKILL.md と同じく、その場では聞かない。仮に決めて `pending_decisions.md` に積み（`reference/pending-decisions.md`）、そのタスクを `parked_tasks` に入れて次のタスクへ進む。後ろのタスクが保留のタスクに依存していて**進められるタスクが無くなったとき**だけ、まとめて聞く。

**f. 終わったら**: そのタスクの行はまだ `[x]` にしない（区切りのマージ後に `mark-segment-done.sh` が付ける）。次の「区切るか」へ。

### 3. ここで区切るか（タスクを終えるたびに判断する）

次のどれかに当たったら、そこで区切りを仕上げる。どれにも当たらなければ次のタスクへ進む。**タスクの途中では区切らない。**

| 条件 | 理由 |
|---|---|
| `git diff --shortstat {diff_base}...HEAD` の変更行（追加 + 削除）が **600 行**を超えた | レビューと人が読める大きさに収める |
| `[Infra]` のタスクがまとまり、次のタスクがその反映を前提にする | main へのマージで apply されるリポジトリでは、マージして反映されるまで後続のアプリが動かない |
| 1 つの機能（REQ）が端から端まで動くところまでできた、かつ変更行が 300 行を超えた | まとまりのある単位で PR にする |
| 次のタスクが保留のタスクに依存している | 未確定の前提の上に積まない |
| hook `context-guard.sh` が閾値を越えたと知らせた（`doc/process/.context_status` が `over=1`） | 下の「文脈」 |
| 残りのタスクが無い | — |

- `kind` が `fix` / `refactor` なら区切らない（全タスクで 1 本の PR）
- 区切った理由は 1 行で PR の説明に書く（例「T-04〜T-06。変更 640 行に達したため」）。理由の記録は、しきい値を見直す材料になる

### 4. 区切りを仕上げる

1. **全体のテスト・lint・型検査**をメインの作業ディレクトリで実行する（件数の行だけ読む）。落ちていれば直す（2-d のとおり、まず実装を直す）
2. **カバレッジとミューテーション確認**: `prompts/dev.md` の手順 3 の分岐カバレッジ（変更した関数）と、手順 1 のミューテーション確認（規約 `testing.md`）を、この区切りの差分全体に対して行う（ミューテーションは影響の大きい分岐を最大 5 件）。生き残った変異はテストを強化する
3. **テストの書き換えの洗い出し**: `${CLAUDE_SKILL_DIR}/scripts/test-drift.sh {diff_base}` を実行する（Read した SKILL.md の中では `CLAUDE_SKILL_DIR` は `dev-flow-implementation` のディレクトリ）。`DRIFT` の行が 2-d の理由つきのものだけであることを確かめる。理由の無い書き換えがあれば、テスト定義書どおりに戻すか、理由を書く
4. **セルフレビュー**: `prompts/dev.md` の手順 4.8 と `prompts/qa.md` の手順 4.8 の観点で、`git diff {diff_base}...HEAD` を自分で確かめて直す
5. **完了 JSON** を `doc/process/results/seg-{K}.json` に書く（レビュアーと台帳が読む）:

```json
{
  "status": "completed",
  "segment": "seg-K",
  "tasks": ["T-04", "T-05", "T-06"],
  "split_reason": "変更 640 行に達したため",
  "confidence": 0.8,
  "uncertainty_points": ["…"],
  "doc_issues": [],
  "result": {
    "lint": {"exit_code": 0},
    "unit_tests": {"passed": 120, "failed": 0, "skipped": 0},
    "tests": {"passed": 45, "failed": 0},
    "mutation": [{"file": "app/x.py", "line": 12, "operator": "cmp-ge", "killed": true}],
    "test_drift": [{"commit": "abc1234", "file": "tests/test_x.py", "reason": "TC-002 の入力をテスト定義書どおりに直した"}],
    "review_responses": []
  }
}
```

### 5. レビュー（区切りごとに 1 回、修正は最大 3 回）

1. レビュー用の作業ツリーを切り出す: `${CLAUDE_SKILL_DIR}/scripts/ensure-worktree.sh int {app|infra} seg-{K}`（メインの作業ディレクトリが `dev/seg-{K}` にいる状態で実行する。今の HEAD から毎回作り直し、依存物もコピーする。`{app|infra}` は区切りのタスクに `[App]` があれば `app`）。出力の最後の行が `{REVIEW_WORKTREE}`。codex の `wait` は、レビュアーが作業ツリーに残した変更を元に戻す。メインの作業ディレクトリで直接動かすと、待っている間に自分が書いたファイルまで戻されるので、必ず切り出したツリーで動かす
2. プロンプトを組み立てる: `prompts/reviewer-solo.md` の説明どおりに、reviewer-solo・reviewer-dev・reviewer-qa を置換して連結し、`doc/process/reviews/prompts/seg-{K}-r{R}.md` に Write する。`{TEST_DRIFT}` には 4-3 の出力をそのまま入れ、`{REVIEW_CHECKLIST}` は SKILL.md「プロンプトへの注入」の 1 と同じものを入れる
3. 動かす: エンジンの選び方・起動・待ち方・失敗したときは `dev-flow/reference/codex-review.md`（種別 `impl`、cwd は `{REVIEW_WORKTREE}`、出力は `doc/process/reviews/seg-{K}-r{R}.json`）。codex が使えない、または `reviewer_engine` が `claude` のときだけ、同じプロンプトで `Agent(model="opus", name="solo-reviewer-seg-{K}")` を 1 つ起動する
4. 要点だけを読む: `jq -c '{status, n: (.findings | group_by(.severity) | map({(.[0].severity): length}) | add), needs_human: [.uncertainty_verdicts[]? | select(.verdict == "needs_human") | .point]}' doc/process/reviews/seg-{K}-r{R}.json`
5. `changes_requested` なら、指摘の全件を Read して blocker / major をすべて直し、指摘ごとに「どう直したか / 直さなかった理由」を完了 JSON の `result.review_responses` に書く。直したら 4-1〜4-3 をやり直し、1 に戻って再レビューする（`{PREV_REVIEW_FILE}` と `{PREV_REVIEWED_COMMIT}` を渡す）
   - 2 回目以降の `changes_requested` では、SKILL.md STEP D の「もぐら叩きの検知」（`repeat-bypass.sh`）を行い、当たれば方式を見直す
   - 「グループの範囲で直せない指摘」（SKILL.md STEP D の表）は同じ扱い（「グループ」は「区切り」と読む）
   - `uncertainty_verdicts` の `needs_human` は `pending_decisions.md` に積み、仮の案で進める
   - 3 回直しても blocker / major が残ったら、PR を作らずに「この指摘を残したまま PR にする / もう 1 回直す」を `pending_decisions.md` に積み、ここで人間に聞く（solo は順に進むので、後ろのタスクを先に進められない）
6. 承認されたら、`git worktree remove --force {REVIEW_WORKTREE}` と `git branch -D int/{app|infra}-group-seg-{K}` で後片付けする

### 6. PR を作る

- `git push -u origin dev/seg-{K}` してから、`--base "{base_branch}"` で 1 本作る。番号を `implementation_progress.pr_numbers["seg-{K}"]` に**配列**で書く
- タイトル: `feat: 区切り {K}（T-04〜T-06）{いちばん大きいタスクの要約}`（fix なら `fix:`、refactor なら `refactor:`）
- ラベル: タスクに `[App]` があれば `app`、`[Infra]` があれば `infra`（両方なら両方）
- 説明（`--body-file` で渡す）: タスクの ID と内容、区切った理由（3 の 1 行）、テストの件数 1 行、`test_drift` の件数と理由、レビューと完了 JSON のパス、人の作業があればその 1 行
- **Draft にしない**（SKILL.md STEP E と同じ）

### 7. マージ

SKILL.md STEP G のとおり（doc_issues はその場で聞かない・自動マージ・CI の待ち方・`reference/merge-ops.md`）。Dev / QA の順序は無いので、PR は 1 本をそのままマージする。人間のマージ待ちになったら、状態を state.json に残して止める（次の `/dev-flow` で「事前準備」の再開から続く）。

### 8. 区切りのマージ後

`gh pr view <N> --json state` で `MERGED` を確かめてから:

1. `git switch {base_branch} && git pull --ff-only`、ローカルとリモートの `dev/seg-{K}` を消す
2. 「実バージョンの書き戻し」のタスクを含む区切りなら、SKILL.md STEP H の 2 を行う
3. レビューの指摘の集約: SKILL.md STEP H の 3 を `doc/process/reviews/seg-{K}-*.json` に対して行う
4. `${CLAUDE_SKILL_DIR}/../dev-flow/hooks/mark-segment-done.sh {K} {T-04,T-05,T-06} {PR番号}` を 1 回の Bash で実行する（チェックリストの `[x]` 化・`completed_segments` / `pr_numbers` / `last_task` / `segment` の更新・台帳への追記・1 コミット。冪等）
5. 次の区切りへ（1 に戻る）

## 文脈

solo ではテストの出力・コード・仕様の節がすべて自分の会話に入る。会話が長いほど 1 ターンが高くつくので、次を守る。

- テスト・lint は終了コードと件数の行だけ（`| tail -n 5`）、`gh` は `--json … -q`、ファイルは `grep -n` と `sed -n` で必要な行だけ読む
- 手順書（SKILL.md・この reference・`prompts/*.md`）は、この会話で既に読んでいれば読み直さない（compact と `/clear` の後だけ読み直す）
- **区切りの後で文脈が閾値を超えていたら止める**: 8 の後に `doc/process/.context_status` が `over=1` なら、次の区切りを始めずに「区切り {K} まで完了しました。文脈を空にするため `/clear` してから `/dev-flow` で続けてください（文脈 {tokens}k トークン）」と伝えて終える（`stage_history` の `outcome` は「区切りで中断」）。区切りの途中で閾値を超えたときは、今のタスクを終えたところで区切る（3 の表）

## Plan Repair

計画の誤り（チェックリストのタスクでは要件・仕様を満たせない）に気付いたら、SKILL.md の Plan Repair と同じ条件で `next_stage` を `"plan_repair"` にする。solo の consistency の mini モードは、`last_task` より後の未完了のタスクだけを作り直す（完了したタスクの行と ID は残し、新しいタスクには続きの番号を振る）。作業中の区切りのブランチにコミットがあれば、先にその区切りを仕上げて PR にしてから Plan Repair に入る。

## 全タスク完了後

SKILL.md「全グループ完了後」の 1〜4 を行う（「グループ」は「区切り」、`completed_groups` は `completed_segments` と読む）。`verify-remote-state.sh --expect-merged` は `pr_numbers` の全 PR を確かめる。
