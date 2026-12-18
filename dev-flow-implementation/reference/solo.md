# solo プロファイルの implementation（1 つのエージェントで上から順に作る）

`state.json.profile == "solo"` のとき、implementation は SKILL.md の「チーム種別と層」「事前準備」の STEP 0-a・0-c、「グループ実行ループ」、STEP A〜H の代わりにこのファイルに従う。STEP 0-b（ベースブランチの確認）、「全グループ完了後」の 1〜4、「エラーハンドリング」は SKILL.md のまま使う（「グループ」は「区切り」と読み替える）。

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
   - **形を確かめる**: `completed_groups` や `total_groups` があり `segment` が無ければ、quality / cost の run の進捗が残っている。続けずに「quality / cost の implementation の進捗が残っています。`/dev-flow --profile=solo --from=consistency` でチェックリストから作り直してください」と伝えて終える
   - `pr_numbers` にあり `completed_segments` に無い区切りの PR を `gh pr view <N> --json state` で確かめる。`MERGED` なら「区切りのマージ後」を、`OPEN` なら「マージ」を、`CLOSED` なら下の「閉じられた PR」に従う
   - `segment_branch` が残っていれば、そのブランチに戻って続ける（`segment_tasks` のタスクは実装済み。`task_start` があれば、そのタスクは途中なので「タスクを取り消すとき」の手順で始める前に戻してからやり直す）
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

区切りの途中では次も持つ。

| フィールド | 意味 |
|---|---|
| `segment_branch` / `diff_base` | 区切りのブランチ（`dev/seg-{K}`）と、切ったときのベースの HEAD |
| `segment_tasks` | この区切りで実装を終えたタスク ID（まだマージしていないので `[x]` ではない） |
| `task_start` | 今取りかかっているタスクを始める前の HEAD（タスクを終えたら消す） |

`parked_tasks` は保留にしたタスクと `pending_decisions.md` の番号（`{"T-07": ["P-2"]}`）、`closed_prs` は閉じられた PR の履歴。state.json は Read してから Write / Edit で書く（`jq … > tmp && mv` は hook が拒否する）。

**state.json とチェックリストは区切りのコミットに入れない。** solo はメインの作業ディレクトリで区切りのブランチに乗ったまま state.json を書き換えるので、それらは未コミットの変更のまま持ち歩き、ベースブランチの上で `mark-segment-done.sh` がまとめてコミットする。タスクのコミットは `git add <ファイル>` でファイルを指定する（`git add -A` / `git commit -a` を使わない）。

**タスクを始めるときは、`doc/process/` の外に未コミットの変更が無いこと**（`git status --porcelain -- . ':!doc/process'` が空）を確かめてから `task_start` を書く。前のタスクの変更が残っていれば、先にコミットするか捨てる。こうしておくと、取り消しで消えるのはそのタスクの変更だけになる。

**タスクを取り消すとき**（2-e・2-f・再開時の `task_start`）は、`doc/process/` の中身（未コミットの state.json など）を一時ディレクトリに写してから戻し、書き戻す。1 行で実行し、どこかで失敗したら先へ進まない（`task_start` も消さない。写した先のパスを人間に伝える）:

```bash
KEEP="$(mktemp -d)" && cp -a doc/process/. "$KEEP"/ && git reset -q --hard {task_start} && git clean -fdq -- . ':!doc/process' && cp -a "$KEEP"/. doc/process/ && rm -rf "$KEEP"
```

`git stash push -- doc/process` は使わない（ステージ済みのほかの変更まで退避して、`pop` でコンフリクトする）。`git reset --hard` だけだと state.json の書き換えが消える。成功したら `git status --porcelain -- . ':!doc/process'` が空であることを確かめる。

**残りのタスク**は「`[x]` でなく、`segment_tasks` にも `parked_tasks` にも無いタスク」。そのうち、依存先（タスク文の SC-NN・前提の機能・インフラ）が保留中のタスクに当たらないものが**実行できるタスク**。`last_task` は記録のためだけにあり、どこから続けるかの判断には使わない（保留を飛ばして先のタスクを終えることがあるため）。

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
git push origin {base_branch}   # 前の区切りの完了コミットが送れていなければ送る（中断からの再開を含む）
git rev-list --count origin/{base_branch}..{base_branch}   # 0 であること（0 でなければ次の PR の差分に混ざるので、原因を直す）
git switch -c dev/seg-{K}
git rev-parse HEAD   # これを diff_base に書く
```

`implementation_progress.segment_branch` と `diff_base` を書き、`segment_tasks` を `[]` にする。

### 2. タスクを 1 つずつ処理する

実行できるタスク（「事前準備」の定義）のうち、いちばん上のものを取る。取ったら `task_start` に今の HEAD（`git rev-parse HEAD`）を書く。仕様は、タスクに書かれた ID と節番号を `grep -n` で探して必要な行だけ読む（仕様書・要件定義書を丸ごと Read しない。読んだ節は会話に残るので、同じ節を読み直さない）。

**a. 既存コードの確認（`mode = "incremental"`）**: `prompts/dev.md` の手順 0 と `prompts/qa.md` の手順 0 に従う。

**b. テストを先に書く（タスクに TC があるとき）**

1. TC を仕様テスト（Feature / 結合 / E2E）にする。書き方は `prompts/qa.md` の手順 1・2・2.5 と `reference/conventions/testing.md` に従う。**期待値はテスト定義書・API 仕様書の値だけから書く**（まだ実装が無いので、実装から写しようがない状態で書き切る）
2. lint と、そのテストだけを実行する。落ちる理由が「実装が無い」（未定義・404・未実装の例外）であることを確かめる。構文エラー・セットアップの誤りで落ちているなら直す
3. 失敗の件数と理由の行（例 `3 failed — NameError: name 'register' is not defined`）を控える（完了 JSON の `result.test_first` に書く）
4. コミットする: **テストのファイルだけ**を入れ、`test({team}): TC-001〜TC-003 の仕様テスト` に `Tests: TC-001, TC-002, TC-003` と `Task: T-04` のフッターを付ける（実装のファイルが入ると `test-drift.sh` が `MIXED` を出す）

TC が無いタスク（共通部品・基盤・リファクタ）は b を飛ばし、c でユニットテストと一緒に書く。

**c. 実装する**

1. `prompts/dev.md` の手順 1（書く前に探す・共通部品を使う・規約）、2（ブロッカーチェック）、3（lint / 型検査 / テスト）、4（コミット）、4.5（設計判断の記録）に従う。ユニットテスト（分岐網羅）は実装と同じコミットに入れる
2. このタスクの仕様テストを含めて、**全テストが通る**ことを確かめる。出力はファイルに書き、コマンド自身の終了コードと末尾だけを読む（`cmd > /tmp/t.log 2>&1; echo "exit=$?"; tail -n 5 /tmp/t.log`。`cmd | tail` だと失敗しても終了コードが 0 になる）
3. コミットに `Implements: REQ-001, API-001` と `Task: T-04` を付ける（`Tests:` はユニットテストの TC があるときだけ）

**d. テストを直したくなったとき**

- テストが落ちるのは、まず実装の誤りとして扱う。テストを実装に合わせない
- テストがテスト定義書を読み違えていた（タイプミス・セットアップの誤り・TC と違う入力）ときだけテストを直す。**別のコミット**にし、件名を `test: TC-NNN のテストの誤りを直す（テスト定義書どおり）` とし、理由を区切りの完了 JSON の `test_drift` に書く
- テスト定義書そのものが誤っている・曖昧なときは、テスト定義書もテストも変えない。`doc/process/doc_issues.md` に記録し（`reference/doc-issues.md`）、仮の解釈を `pending_decisions.md` に積んで進める

**e. 人間の判断が要るとき**: SKILL.md と同じく、その場では聞かない。仮に決めて `pending_decisions.md` に積み（`reference/pending-decisions.md`）、仮の決めで進められるならそのまま続ける。進められない（仮に決めると作り直しになる）ときは、そのタスクを `parked_tasks` に入れ、そのタスクを「タスクを取り消すとき」の手順で取り消して（区切りに未完了のコミットを残さない）、次の実行できるタスクへ進む。**実行できるタスクが無くなったのに保留が残っているとき**（保留に依存するタスクだけが残ったときも）は、区切りを仕上げてから（区切りにタスクがあれば）まとめて聞き、回答を反映して `parked_tasks` から外す。保留が 1 つでも残っている間は test に進まない。

**実装にインフラの apply の結果が要るとき**（apply して初めて決まる ARN・エンドポイントなどを、アプリのコードや設定に書く必要がある）: 区切りの PR は `feature/*` にマージするだけで apply されないので、待っても揃わない。値を設定（環境変数・パラメータストア）から読む形にできるならそうして進め、実際の値は「手動 QA タスク」に書く。それができないなら、そのタスクを上の手順で保留にし、「インフラを apply して値を教えてほしい」を `pending_decisions.md` に積む。

**f. 計画の誤りに気付いたとき**（チェックリストのタスクでは要件・仕様を満たせない）: 今のタスクを「タスクを取り消すとき」の手順で取り消し、下の「Plan Repair」へ。

**g. 終わったら**: そのタスクの行はまだ `[x]` にしない（区切りのマージ後に `mark-segment-done.sh` が付ける）。`segment_tasks` にタスク ID を足し、`task_start` を消す。次の「区切るか」へ。

### 3. ここで区切るか（タスクを終えるたびに判断する）

次のどれかに当たったら、そこで区切りを仕上げる。どれにも当たらなければ次のタスクへ進む。**タスクの途中では区切らない。**

| 条件 | 理由 |
|---|---|
| `git diff --shortstat {diff_base}...HEAD` の変更行（追加 + 削除）が **600 行**を超えた | レビューと人が読める大きさに収める |
| `[Infra]` のタスクがまとまり、次が `[App]` のタスク | インフラとアプリは見る観点と CI が違うので、PR を分けてレビューしやすくする |
| 1 つの機能（REQ）が端から端まで動くところまでできた、かつ変更行が 300 行を超えた | まとまりのある単位で PR にする |
| 次のタスクが保留のタスクに依存している | 未確定の前提の上に積まない |
| hook `context-guard.sh` が閾値を越えたと知らせた（`doc/process/.context_status` が `over=1`） | 下の「文脈」 |
| 残りのタスクが無い | — |

- `kind` が `fix` / `refactor` なら区切らない（全タスクで 1 本の PR）
- **インフラの反映は待たない。** 区切りの PR のマージ先はベースブランチ（`feature/*`）で、main へのマージで apply されるリポジトリでも、この時点ではまだ反映されない（quality / cost と同じ）。反映済みのインフラが無いと確かめられないことは、自動テストでは差し替え（スタブ・ローカルの代替）で確かめ、実環境での確認はチェックリストの「手動 QA タスク」に書く
- 区切った理由は 1 行で PR の説明に書く（例「T-04〜T-06。変更 640 行に達したため」）。理由の記録は、しきい値を見直す材料になる

### 4. 区切りを仕上げる

1. **全体のテスト・lint・型検査**をメインの作業ディレクトリで実行する（2-c-2 と同じく、終了コードと末尾だけを読む）。落ちていれば直す（2-d のとおり、まず実装を直す）
2. **カバレッジとミューテーション確認**: `prompts/dev.md` の手順 3 の分岐カバレッジ（変更した関数）と、手順 1 のミューテーション確認（規約 `testing.md`）を、この区切りの差分全体に対して行う（ミューテーションは影響の大きい分岐を最大 5 件）。生き残った変異はテストを強化する
3. **テストの書き換えの洗い出し**: `${CLAUDE_SKILL_DIR}/scripts/test-drift.sh {diff_base} --checklist doc/process/task_checklist.md` を実行する（終了コード 2 は走査の失敗なので、原因を直すまで先へ進まない）（Read した SKILL.md の中では `CLAUDE_SKILL_DIR` は `dev-flow-implementation` のディレクトリ）。`DRIFT` の行が 2-d の理由つきのもの（と、`status: modified` の TC の期待値の更新）だけであることを確かめる。理由の無い書き換えがあれば、テスト定義書どおりに戻すか、理由を書く。`SPEC`（テスト定義書の変更）は `doc_issues` に記録が無ければ戻す。`ORDER` / `MIXED` が出たら、そのタスクのテストを先にコミットし直す（順序が守られていない記録をそのままレビューに出さない）
4. **セルフレビュー**: `prompts/dev.md` の手順 4.8 と `prompts/qa.md` の手順 4.8 の観点で、`git diff {diff_base}...HEAD` を自分で確かめて直す。直したらコミットする（`fix: セルフレビューの指摘を直す` に `Task:` を付けない）。直した後は 1〜3 をやり直す
5. **完了 JSON** を `doc/process/results/seg-{K}.json` に書く（レビュアーと台帳が読む。`test_first` はタスクごとの、テストを先にコミットしたときの記録）:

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
    "test_first": [{"task": "T-04", "tests_commit": "def5678", "red": "3 failed — NameError: name 'register' is not defined", "impl_commit": "abc9012", "green": "3 passed"}],
    "test_drift": [{"commit": "abc1234", "file": "tests/test_x.py", "reason": "TC-002 の入力をテスト定義書どおりに直した"}],
    "review_responses": []
  }
}
```

6. **コミット漏れの確認**: `git status --porcelain -- . ':!doc/process'` が空であること。テスト・洗い出し・レビュー・push はすべて同じ HEAD を相手にするので、未コミットの修正を残したままレビューに進まない

### 5. レビュー（区切りごとに 1 回、修正は最大 3 回）

1. レビュー用の作業ツリーを切り出す: `${CLAUDE_SKILL_DIR}/scripts/ensure-worktree.sh int {app|infra} seg-{K}`（メインの作業ディレクトリが `dev/seg-{K}` にいる状態で実行する。今の HEAD から毎回作り直し、依存物もコピーする。`{app|infra}` は区切りのタスクに `[App]` があれば `app`）。出力の最後の行が `{REVIEW_WORKTREE}`。codex の `wait` は、レビュアーが作業ツリーに残した変更を元に戻す。メインの作業ディレクトリで直接動かすと、待っている間に自分が書いたファイルまで戻されるので、必ず切り出したツリーで動かす
2. プロンプトを組み立てる: `prompts/reviewer-solo.md` の説明どおりに、reviewer-solo・reviewer-dev・reviewer-qa を置換して連結し、`doc/process/reviews/prompts/seg-{K}-r{R}.md` に Write する。`{TEST_DRIFT}` には 4-3 の出力をそのまま入れ、`{REVIEW_CHECKLIST}` は SKILL.md「プロンプトへの注入」の 1 と同じものを入れる
3. 動かす: エンジンの選び方・起動・待ち方・失敗したときは `dev-flow/reference/codex-review.md`（種別 `impl`、cwd は `{REVIEW_WORKTREE}`、出力は `doc/process/reviews/seg-{K}-r{R}.json`）。codex が使えない、または `reviewer_engine` が `claude` のときだけ、同じプロンプトで `Agent(model="opus", name="solo-reviewer-seg-{K}")` を 1 つ起動する
4. 要点だけを読む: `jq -c '{status, n: (.findings | group_by(.severity) | map({(.[0].severity): length}) | add), needs_human: [.uncertainty_verdicts[]? | select(.verdict == "needs_human") | .point]}' doc/process/reviews/seg-{K}-r{R}.json`
5. `changes_requested` なら、指摘の全件を Read して blocker / major をすべて直してコミットし（`fix: レビュー指摘を直す（seg-{K} r{R}）`）、指摘ごとに「どう直したか / 直さなかった理由」を完了 JSON の `result.review_responses` に書く。直したら 4-1〜4-3 と 4-6 をやり直し、1 に戻って再レビューする（`{PREV_REVIEW_FILE}` と `{PREV_REVIEWED_COMMIT}` を渡す）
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

1. `git switch {base_branch} && git pull --ff-only`、ローカルとリモートの `dev/seg-{K}` を消す（`git worktree list` にレビュー用の作業ツリーが残っていれば消す）
2. 「実バージョンの書き戻し」のタスクを含む区切りなら、SKILL.md STEP H の 2 を行う
3. レビューの指摘の集約: SKILL.md STEP H の 3 を `doc/process/reviews/seg-{K}-*.json` に対して行う
4. `${CLAUDE_SKILL_DIR}/../dev-flow/hooks/mark-segment-done.sh {K} {segment_tasks をカンマでつないだもの} {PR番号}` を 1 回の Bash で実行する（チェックリストの `[x]` 化・`completed_segments` / `pr_numbers` / `last_task` / `segment` の更新、区切りの途中のフィールドの削除、台帳への追記、1 コミット。冪等）
5. `git push origin {base_branch}` で、4 のコミット（`doc/process/` だけ）をベースブランチに送る。送らないと、次の区切りの PR の差分にこのコミットが入る
6. 次の区切りへ（1 に戻る）

### 閉じられた PR

区切りの PR がマージされずに閉じられていたら（`CLOSED`）、`pending_decisions.md` に積んで人間に聞く（「作り直す / 取り下げる」）。

- **作り直す**: 指摘があればブランチで直し、新しい PR を作る。`pr_numbers["seg-{K}"]` を新しい番号に置き換え、古い番号は `closed_prs`（`[{"segment": "seg-K", "pr": 31, "reason": "…"}]`）に移す（再開時の表示と「全タスク完了後」の確認は `pr_numbers` だけを見るので、古い番号を残すとマージ待ちのままになる）
- **取り下げる**: `pr_numbers` から `seg-{K}` を消して `closed_prs` に移す。ベースブランチに戻り（`git switch {base_branch}`）、ローカルとリモートの `dev/seg-{K}` を消し、`segment_branch` / `diff_base` / `segment_tasks` / `task_start` を消して `segment` を 1 増やす（同じ番号を使い回すと、前のレビューと完了 JSON が混ざる）。区切りのタスクは `[ ]` のまま残るので、計画から外すなら Plan Repair、やり直すなら次の区切りで改めて実装する

## 文脈

solo ではテストの出力・コード・仕様の節がすべて自分の会話に入る。会話が長いほど 1 ターンが高くつくので、次を守る。

- テスト・lint は終了コードと末尾だけ（2-c-2 の書き方）、`gh` は `--json … -q`、ファイルは `grep -n` と `sed -n` で必要な行だけ読む
- 手順書（SKILL.md・この reference・`prompts/*.md`）は、この会話で既に読んでいれば読み直さない（compact と `/clear` の後だけ読み直す）
- **区切りの後で文脈が閾値を超えていたら止める**: 8 の後に `doc/process/.context_status` が `over=1` なら、次の区切りを始めずに「区切り {K} まで完了しました。文脈を空にするため `/clear` してから `/dev-flow` で続けてください（文脈 {tokens}k トークン）」と伝えて終える（`stage_history` の `outcome` は「区切りで中断」）。区切りの途中で閾値を超えたときは、今のタスクを終えたところで区切る（3 の表）

## Plan Repair

計画の誤り（チェックリストのタスクでは要件・仕様を満たせない）に気付いたら、SKILL.md の Plan Repair と同じ条件で `next_stage` を `"plan_repair"` にする。solo の consistency の mini モードは、`[x]` でも `segment_tasks` でもないタスク（保留中のものを含む）だけを作り直す（完了したタスクの行と ID は残し、新しいタスクには続きの番号を振る）。

入る前に、作業中の区切りを片付ける: 今のタスクのコミットは 2-f で取り消してある。`segment_tasks` にタスクがあれば、その区切りを仕上げて PR にし、マージまで進めてから入る。無ければ区切りのブランチを消し、`segment_branch` / `diff_base` を消す。

## 全タスク完了後

SKILL.md「全グループ完了後」の 1〜4 を行う（「グループ」は「区切り」、`completed_groups` は `completed_segments` と読む）。`verify-remote-state.sh --expect-merged` は `pr_numbers` の全 PR を確かめる。
