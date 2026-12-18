---
name: dev-flow-compliance
description: AI駆動開発フローの compliance ステージ（6/6: 準拠チェック・完了報告）。カバレッジ行列で TC-NNN・API-NNN の実装存在を機械的に検証し、実装がドキュメントに完全準拠しているか確認します。乖離は実装ミス/仕様変更に分類して対応し、完了レポートを生成し、`doc/process/state.json` を `completed` にして（削除せず）フローを終了します。test 通過後、または `--from=compliance` 起動時に使用します。
model: opus
allowed-tools: Read Write Edit Bash AskUserQuestion
disable-model-invocation: true
---


# Stage 6/6 compliance: ドキュメント準拠チェックと完了報告

**`profile == "solo"` のとき:** STEP 2 の準拠チェックと STEP 2.5 のまとめ役は、プロンプトの手順を自分で実行する。STEP 2.5 の読み手は Agent ではなく codex（`review.sh start whole`）で動かす。読み替えは `dev-flow/reference/solo.md`「compliance」。

## 入力

状態ファイル `doc/process/state.json` から読み込み：
- requirements_paths
- test_spec_path
- api_spec_path
- mock_path
- is_api
- is_gui
- tech_stack

## STEP 0: 検証範囲の決定（kind による）

`state.json.kind` で STEP 1〜2 の対象 ID を絞る：

| kind | 対象 |
|---|---|
| `feature` | 全 REQ / TC / API |
| `change` | テスト定義書・API 仕様書で `status: added` / `status: modified` の ID、およびそれらが `covers` する REQ |
| `fix` | `status: added` の TC（再現テストケース）のみ。加えて test ステージの全通過を確認する |
| `refactor` | 全 REQ / TC / API（挙動が変わっていないことの確認。ドキュメントに差分が無いことも `git diff {baseline_commit}..HEAD -- doc/` で確認し、差分があれば乖離として報告） |

## STEP 1: カバレッジ行列による機械的検証

ドキュメント準拠チェック（STEP 2）の前に、`doc/process/coverage_matrix.md` を使って以下の機械的検証を実行します。

**coverage_matrix.md が存在しない場合:** この STEP 1 をスキップして STEP 2 に進みます。

**検証手順:**

**1. TC-ID の実在確認:**

```bash
# テストファイルを列挙
find . -type f \( -name "*_test.*" -o -name "*.test.*" -o -name "*.spec.*" \) \
  ! -path "*/.git/*" ! -path "*/node_modules/*"
```

coverage_matrix.md に記載された各 TC-NNN が、実際のテストファイル内に存在するかを確認します。判定は次の優先順：

1. テスト定義書 frontmatter の `test_cases[].implemented_by`（`path::関数名`。bootstrap 由来の TC と、それに倣って実装された TC が持つ）→ そのファイルに関数名が存在するか Grep
2. テスト名または関数名に TC-NNN が含まれるか
3. REQ-NNN を covers している旨のコメントがあるか

**2. API-ID の実在確認:**

coverage_matrix.md に記載された各 API-NNN のエンドポイント（method + path）が、実装コードのルート定義に存在するかを確認します。

**3. 実装コードの REQ-ID 到達確認（任意）:**

可能であれば、実装コードのコメントまたはコミットメッセージに REQ-NNN が含まれるかを確認します：

```bash
git log --oneline --all | grep -E "REQ-[0-9]+" | head -20
```

**4. 検証レポートの生成:**

```markdown
## カバレッジ行列検証レポート

| REQ-ID | TC確認 | API確認 | 判定 |
|---|---|---|---|
| REQ-001 | ✅ TC-001, TC-002 実在 | ✅ POST /auth/login 実在 | OK |
| REQ-002 | ❌ TC-003 が見つからない | ✅ | 準拠違反 |
```

**準拠違反の場合:** STEP 2 の通常チェックと合わせて乖離として報告します。

---

## STEP 2: ドキュメント準拠チェック

テスト通過後、実装がドキュメントに完全に準拠しているかを確認します。

**原則: ドキュメントが正です。乖離が見つかった場合は実装を修正してください。**

以下のプロンプトで Agent を起動（同期実行、`run_in_background=false`, `model="opus"`）：

---
**ドキュメント準拠チェックプロンプト**

実装がドキュメントに完全に準拠しているかを確認してください。

**厳守事項: ドキュメントが正です。実装ファイルのみ修正し、ドキュメントは変更しないこと。乖離が発見された場合は「その場での即時調整」を行わず、必ず以下のカテゴリ分類と対応フローに従うこと。**

ドキュメント:
- 要件定義書（全ファイルを順に読み込んでください）: {REQUIREMENTS_PATHS}
- テスト定義書: `{TEST_SPEC_PATH}`
- API仕様書（IS_API=true の場合）: `{API_SPEC_PATH}`

技術スタック: `{tech_stack}`

### 手順

**1. 実装ファイルの列挙と読み込み**

まず Bash でプロジェクトの実装ファイルを列挙する（テストファイルを除く）：

```bash
# ソースファイルを列挙（テストファイル・設定ファイル・node_modules 等を除外）
find . -type f \
  \( -name "*.py" -o -name "*.ts" -o -name "*.tsx" -o -name "*.js" -o -name "*.go" \) \
  ! -path "*/node_modules/*" \
  ! -path "*/.git/*" \
  ! -path "*/dist/*" \
  ! -path "*/__pycache__/*" \
  ! -name "*.test.*" \
  ! -name "*.spec.*" \
  ! -name "*_test.*" \
  | sort
```

列挙されたファイルを Read ツールで読み込む。ファイル数が多い場合は API 仕様書のエンドポイント一覧を基準に、関連するハンドラ・サービスファイルを優先して読み込む。

**`kind` が `change` / `fix` のときは全ファイルを読まない。** 読むのは次のものだけ（全実装を読むと、小さい change でもここだけで数分かかる）：
- `git diff --name-only {DIFF_BASE}..HEAD` に出る実装ファイル（ドキュメント・テストを除く）。`{DIFF_BASE}` は `state.json.diff_base_commit`（implementation が `baseline_commit` を進める前の値）。無ければ `base_branch` の分岐元（`git merge-base origin/main HEAD` 等）を使い、それも決まらなければ全ファイルを読む
- 対象 ID（STEP 0）の API のルート定義と、そのハンドラ・サービス

乖離の検出（手順 2）も対象 ID の範囲だけで行う。差分の外で気付いた乖離は「対象外で見つけたもの」として報告に書くだけにする（直さない）。

**2. 乖離の検出**

以下の観点でドキュメントと実装を比較する：
- 要件定義書の全機能要件が実装されているか
- API仕様書のエンドポイント・リクエスト/レスポンス定義と実装が一致しているか
- ドキュメントに定義されていない機能・エンドポイントが実装に混入していないか

**3. 乖離の分類**

各乖離を以下のカテゴリに分類する：

- **A: 実装ミス**（ドキュメントが正しく、実装がドキュメントに従っていない）
  - 例：未実装の機能、エンドポイントの仕様違い、ドキュメントにない独自実装の混入
- **B: ドキュメントの記述ミスの疑い**（実装側の判断が正しく、ドキュメントに誤りがある可能性がある）
  - 例：実装してみて初めて判明した仕様の矛盾・不整合
- **B0: 仕様書への追記で済むもの**（B のうち、ドキュメントに書かれていない実装の細部で、書き足しても要件・TC・既存の記述を一つも変えないもの）
  - 例：仕様書に無い補助スクリプト・ワークフローのステップ、任意の設定キーのスキーマへの記載漏れ、運用ドキュメントへの手順の追記
  - 要件定義書の変更、既存の記述の書き換え・削除、TC の期待値に関わるもの、外から見える挙動の追加は B0 にしない（B にする）。迷ったら B

**4. A カテゴリの自動修正**
- テストが無い TC は、ここではテストを書かない（PR とレビューを通らないテストが入る）。`next_stage` を `plan_repair` にして QA タスクとして足させ、implementation に戻す（仕様にある TC のテストを足すだけなので人間には聞かない）。consistency の取りこぼしなので、原因（TC の振り直し等）を完了報告に書く
- 実装を Edit ツールで修正する
- 修正後、変更をコミットする：
  ```bash
  git add {修正したファイル}
  git commit -m "fix: ドキュメント準拠修正 - {修正内容の概要}"
  ```
- コミット後、完了報告に「test 再実行が必要」と記載する

**4.5. B0 カテゴリの報告**

B0 は人間に聞かない。次の形式で報告し、メインオーケストレーターが仕様書（API 仕様書・インフラ仕様書・運用ドキュメント）に追記してコミットする（`docs: 準拠チェックで見つかった記載漏れを追記`）。追記だけなので consistency には戻さない。完了レポートの「仕様書に追記したもの」に一覧を載せ、人間が後から取り消せるようにする：

```
### 仕様書への追記（B0）
- **追記先**: （ファイルと節）
- **追記する内容**: （実装の現状をそのまま書いた文案）
- **B0 とした理由**: （要件・TC・既存の記述を変えないこと）
```

2026-10 の homelab-base では、B0 にあたる 5 件と B の 2 件をまとめて夜間に聞き、回答まで 15 時間止まった。回答は 7 件とも「仕様書に追記」だった。

**5. B カテゴリの報告**

以下のフォーマットで報告し、メインオーケストレーターが AskUserQuestion で人間に判断を仰ぐ：

```
## ドキュメント準拠チェック - 仕様変更の確認

### 確認が必要な乖離

#### 乖離 1
- **内容**: （具体的な乖離の説明）
- **実装の状態**: （現在の実装内容）
- **ドキュメントの記述**: （該当箇所）
- **推奨**: （実装を直すべきか、仕様変更として承認すべきか）

（乖離ごとに繰り返す）
```

人間の判断：
- 「実装を修正する」→ A カテゴリと同様に実装を修正し、test 再実行が必要と記載
- 「仕様変更として承認する」→ **仕様変更フロー**を実行する

**6. 乖離なしの場合**
- 完了を報告して STEP 3 へ進む

---

**仕様変更フロー（「仕様変更として承認する」が選択された場合）**

メインオーケストレーターが以下を順に実行する：
1. 承認された変更内容で該当ドキュメント（要件定義書・API仕様書）を Edit ツールで修正する
2. `doc/process/state.json` の `next_stage` を `"consistency"` に戻して保存する
3. `doc/process/task_checklist.md` の「ステージ進捗」を以下に戻す（hook 導入環境では state.json 書き込み時に自動同期されるので不要）：
   - `- [x] 3. consistency: ...` → `- [ ]`
   - `- [x] 4. implementation: ...` → `- [ ]`（完了済みだった場合）
   - `- [x] 5. test: ...` → `- [ ]`（完了済みだった場合）
4. 人間に「仕様変更を反映しました。`/dev-flow` を実行して consistency（整合性チェック）からやり直してください」と通知する

---

**test 再実行フロー（A カテゴリ修正後）**

1. `doc/process/state.json` の `next_stage` を `"test"` に戻して保存する
2. `doc/process/task_checklist.md` の「ステージ進捗」を以下に戻す（hook 導入環境では自動同期されるので不要）：
   - `- [x] 5. test: ...` → `- [ ]`
3. 人間に「実装を修正しました。`/dev-flow` を実行して test（テスト実行）からやり直してください」と通知する

---

## STEP 2.5: 全体レビュー（グループをまたいで全行を読む）

グループごとのレビューは差分だけを見るので、グループをまたぐ不具合（入力が消える経路・時間の予算の超過・一部の失敗で「問題なし」にする集約）と、同じ関心事がグループごとに違うやり方で作られていること（実装ごとのずれ）は、構造的に見えない。2026-11 に photo-incident-triage（4.4 万行・約 90 グループ）のソースを束に分けて全行読ませたところ、レビュー約 290 件・テスト 1.8 万件をすり抜けた重大な不具合が 5 件見つかった（5 束・1 束約 25 万トークン・最長 8 分）。

**いつやるか:**

| kind | quality | cost |
|---|---|---|
| `feature` | やる | やる |
| `change` / `refactor` | やる（実装の差分が 3 グループ以上のとき。それ未満は飛ばす） | 飛ばす |
| `fix` | 飛ばす | 飛ばす |

飛ばしたら完了報告の「全体レビュー」に「対象外（kind・グループ数）」と書く。

**手順:**

1. 束に分ける: `python3 ${CLAUDE_SKILL_DIR}/scripts/split-source.py` をプロジェクトのルートで実行する（`doc/process/reviews/whole/chunks.json` に、実装のソースをパスの順に 1 束 9,000 行・最大 6 束で分けたものが書かれる。標準出力は 1 行の要約だけ）。実装が 0 行なら飛ばす
2. 読み手を起動する: 束ごとに `prompts/whole-review-reader.md` を Read してプレースホルダーを置換し、**全束の Agent を 1 つのメッセージに並べて**起動する（`name="whole-review-reader-{N}"`、`model` は quality: `"opus"` / cost: `"sonnet"`）。`{FILES}` には chunks.json のその束のファイル一覧を、`{SYSTEM_SUMMARY}` には要件定義書の概要の節を 5〜10 行に縮めたものを入れる。読み手の最終回答は 1 行だけ。結果は `doc/process/reviews/whole/reader-{N}.json`（作業ファイル。git で追跡しない）
3. まとめ役を起動する: 全員の完了を受けたら、`prompts/whole-review-merger.md` を Read して置換し、1 つ起動する（`name="whole-review-merger"`、`model="opus"`）。まとめ役は重大な指摘を自分で確かめ（`confirmed` / `refuted` / `unverified`）、一覧を突き合わせて横断的な関心事のずれを表にし、共通部品の台帳の「既存の重複」「候補」に追記する。結果は `doc/process/whole-review/result.json` と `report.md`（git で追跡する）
4. 読み手かまとめ役が途中で終わったら、同じ `name` で 1 回だけ起動し直す。それでも結果が無い束は、完了報告に「読めなかった束: {N}（ファイル）」と書いて先へ進む

**結果の扱い:** 全体レビューの指摘は、**この run では直さない**（ドキュメント準拠の乖離ではなく、直すと test からやり直しになる）。人間にも聞かず、フローも止めない。完了報告に載せ、Issue にするか・次の `fix` / `change` の run にするかは人間が決める。`confirmed` の critical があるときだけ、完了報告の先頭に 1 行で書く。

---

## STEP 3: 人間への完了報告

準拠チェック完了（乖離なし）を確認したら、以下の形式で報告：

```markdown
## 開発フロー完了レポート

### 成果物
- 要件定義書: {REQUIREMENTS_PATHS}
- テスト定義書: {TEST_SPEC_PATH}
- API仕様書（API の場合）: {API_SPEC_PATH}
- モック HTML（GUI の場合）: {MOCK_PATH}
- 実装ファイル: （変更・作成したファイル一覧）
- テストファイル: （変更・作成したファイル一覧）

### テスト結果
- 総テスト数: X / 通過: X / 失敗: 0
- セキュリティ TC（タイトルが `セキュリティ: ` の TC）: X 件 / テストあり X 件 / うち本物のエンジンで確かめるもの（`**実行環境**:` の行がある TC）X 件。テストの無いセキュリティ TC があれば ID を並べる（カバレッジ行列の結果から数える。検出器の警告の件数は載せない）
- 不変条件（タイトルが `不変条件: ` の REQ）: X 件 / TC のある不変条件 X 件 / 障害注入の TC X 件（うちテストあり X 件）。TC かテストの無い不変条件があれば REQ-ID を並べる
- テストの量: `python3 ${CLAUDE_SKILL_DIR}/scripts/test-footprint.py`（test ステージのスイート全体の JUnit XML があれば `--junit` に渡す）の結果から「実装 X 行 / テスト X 行（X 倍）・テスト X 件・直列 X 秒」。`recommend` が true なら、続けて「**テストの最適化を勧めます**（{reasons}）。`/dev-flow-test-prune` で、ほかのテストで代わりが利くテストを洗い出して取り除けます（殺せる変異が減らないことを確かめてから PR。マージは人間）」と書く。勧めるだけで、実行はしない
- レビューで実行して確かめた攻撃: X 件（台帳の `serious[].verified`）/ うち回帰テストがあるもの X 件（指摘の入力を `grep -rn` でテストから探す）

### ドキュメント準拠チェック
- 実装修正: （A カテゴリで修正した内容の概要）
- 仕様変更承認: （B カテゴリで人間が承認した仕様変更の概要、なければ「なし」）
- 仕様書に追記したもの: （B0 カテゴリで聞かずに追記した内容と、そのコミット。取り消すなら `git revert` するコミット。なければ「なし」）

### レビュー概要
git log で implementation のコミット履歴を確認し、fix: / chore: プレフィックスのコミットから主な修正内容を要約する：
```bash
git log --oneline --grep="^fix\|^chore" -- .
```
`doc/process/metrics/review-ledger.jsonl` があれば、今回の run の分を集計して、エンジンごとの 1 回目の差し戻し率・往復回数・重大な指摘の系統・自己申告とレビュアーの指摘の食い違いの表をそのまま載せる（数字の解釈は書かない。dev-flow 自体の改修の材料にする）：
```bash
python3 ${CLAUDE_SKILL_DIR}/../tools/flow-metrics.py --ledger . --run "$(jq -r .harness.started_at doc/process/state.json)"
```
台帳が無い・この run の行が無いときは「台帳なし」と書く。

### 全体レビュー
`doc/process/whole-review/report.md` があれば、確かめた重大な指摘（`confirmed`）の表と、横断的な関心事の表をそのまま載せ、件数（`confirmed` / `unverified` / `refuted`）と報告のパスを書く。`confirmed` の critical があれば、レポートの先頭（「## 開発フロー完了レポート」の直後）にも「全体レビューで確かめた重大な不具合が N 件あります（下の「全体レビュー」）」と 1 行書く。飛ばしたときは「対象外（理由）」、読めなかった束があればその束を書く。

### 規約ファイルへの昇格候補
`doc/process/review-findings-backlog.md` があれば、その表を「回数」の多い順に完了報告に載せ、候補ごとに推奨（dev-flow-skills の規約へ / このプロジェクトの `doc/conventions.md` へ / 見送り）と理由を添える。**人間には聞かず、フローも止めない**（人間に確認するのは requirements と spec の 2 か所だけ）。追記もしない。人間が報告を読んで、`doc/conventions.md` への追記や dev-flow-skills への PR を後から決める。
無ければ「レビューで規約外の汎用指摘はありませんでした」と書く。
```

---

## 出力

完了レポートを送信したら、以下を実行：

1. 要件定義書・テスト定義書・API 仕様書・インフラ仕様書の frontmatter に `status: added|modified` があれば、`kind` に関係なく取り除く（`feature` でも既存の文書に差分として足すと付く）（次の run が差分を正しく判定できるように）。要件定義書の `（廃止）` 項目はそのまま残す
2. `doc/process/state.json` を更新して保存（**削除しない**。`tech_stack` / 各パス / `is_*` / `baseline_commit` は次の run が使う）：
   - `next_stage` を `"completed"`
   - `baseline_commit` を `git rev-parse HEAD`（次の change / fix の差分基点）
   - `implementation_progress` を削除
   - `diff_base_commit` と `change_scale` を削除（今回の run だけで使うもの）
   hooks が `task_checklist.md` のステージ進捗を全完了に同期し、`flow.log` に完了を記録する
3. `git add doc/ && git commit -m "docs: {kind} 完了（{task の要約}）"` で仕様書の status 除去と state.json を確定（全体レビューの `doc/process/whole-review/` と、共通部品の台帳への追記も含まれる）
4. 人間に「すべてのステージが完了しました。次の変更は `/dev-flow --kind=change|fix|refactor "内容"` で始められます」と通知
