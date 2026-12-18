# dev-flow スキル集

Claude Code 用の AI 駆動開発フロースキルです。要件定義 → ドキュメント生成 → 整合性チェック → 並列実装 → テスト → 準拠チェック までを一貫したフローとして自動化し、ドキュメントを「唯一の正解」として扱うことで「何を作るか」の認識齟齬を実装前に解消します。

書くのは Claude、レビューは [Codex CLI](https://github.com/openai/codex) という**2 系統のモデルの併用**です。仕様書・実装を書くのは Claude、それをレビューするのは Codex（使えなければ Claude）で、書き手と違うモデルに見させて見落としが重ならないようにしています（「レビュアーは Codex で動かす」）。

---

## クイックスタート

```bash
git clone git@github.com:youmjww-org/dev-flow-skills.git ~/dev-flow-skills
bash ~/dev-flow-skills/setup.sh
```

`~/.claude/skills/` に各スキルへのシンボリックリンクが作成され、`~/.claude/settings.json` に dev-flow の hooks が登録されます（登録前に `settings.json.bak.*` としてバックアップを取ります。hooks が不要なら `setup.sh --no-hooks`）。レビューを Codex で動かすには、Codex CLI を入れてログインしておきます（無くても動きます。そのときはレビューも Claude が行います）。

```bash
npm install -g @openai/codex
codex login
```

あとは Claude Code で次のように起動します。

```
/dev-flow 新機能を実装したい
```

既定は **quality プロファイル**（速さと正確さ優先。オーケストレーターが各ステージを直接実行し、末端の実行者も原則 Opus）です。コストを抑えたいときは `--profile=cost` を付けると、従来の流れ（ステージごとに Haiku の管理エージェントを立て、Sonnet から始めて失敗時に昇格）で動きます。

```
/dev-flow --profile=cost 小さな修正をしたい
```

エージェントの受け渡しを減らしたいときは `--profile=solo` を付けます。オーケストレーターがステージの中の作業もすべて自分で行い、implementation ではグループを作らずにタスクを上から順に実装して、エージェントが決めた区切りごとに PR にします。レビューだけは Codex に任せます（`dev-flow/reference/solo.md`）。

```
/dev-flow --profile=solo 新機能を実装したい
```

各ステージが完了したら `/dev-flow` を再実行するだけで次ステージへ進みます。状態は `doc/process/state.json` に保存されるため、セッションをまたいでも継続できます。

---

## 全体フロー

```mermaid
flowchart TD
    Start(["/dev-flow --kind=… タスク説明"])
    S0["0. bootstrap<br/>既存コードから as-is 文書を逆生成<br/>（導入時に 1 回）"]
    S1["1. requirements<br/>要件定義"]
    H1{{"人間: 要件定義書の承認"}}
    S2["2. spec<br/>仕様書生成（Claude）<br/>→ レビュー（Codex）・公式ドキュメント照合"]
    H2{{"人間: 仕様書のレビュー"}}
    S3["3. consistency<br/>整合性チェック・タスク分解・設計凍結"]
    CTX{"文脈が大きすぎる？<br/>（context-guard）"}
    Clear(["/clear して /dev-flow で再開"])
    S3R["plan_repair<br/>計画修正"]
    S4["4. implementation<br/>並列実装（Claude）<br/>→ レビュー（Codex）→ PR・条件付き自動マージ"]
    PD[/"pending_decisions.md<br/>人間の判断待ちを積む"/]
    S5["5. test<br/>テスト実行（テストは変えずに直す）"]
    S6["6. compliance<br/>準拠チェック・全体レビュー・完了報告"]
    Done([完了])

    Start -. 未導入の既存プロジェクト .-> S0 -. 確認後に打ち直す .-> Start
    Start -->|feature / change| S1 --> H1 --> S2
    Start -->|fix| S2
    Start -->|refactor| S3
    S2 -->|feature / change| H2 --> S3
    S2 -->|fix| S3
    S3 --> CTX
    CTX -->|いいえ| S4
    CTX -->|はい| Clear -.-> S4
    S4 --> S5 --> S6 --> Done
    S4 -. 計画誤り検出 .-> S3R -.-> S4
    S4 -. 判断が要る（そのグループだけ保留） .-> PD -. 動かせるグループが尽きたらまとめて質問 .-> S4

    S0:::optional
    S3R:::optional
    Clear:::optional
    S2:::codex
    S4:::codex
    H1:::human
    H2:::human
    classDef optional stroke-dasharray: 5 5
    classDef codex stroke:#10a37f,stroke-width:2px
    classDef human stroke:#d97706,stroke-width:2px
```

> - 最初のステージは kind で決まります（`feature` / `change` → requirements、`fix` → spec、`refactor` → consistency）。人間が確認するのは橙の 2 か所（`feature` / `change` のときだけ）で、`fix` / `refactor` は compliance まで止まらずに進みます
> - 緑の枠のステージは、Claude が書いたものを Codex がレビューします（Codex が使えなければ Claude がレビュー）
> - implementation の途中では人間に質問しません。判断が要る事柄は仮に決めて `doc/process/pending_decisions.md` に積み、進めないグループだけを保留にして、動かせるグループが無くなったときにまとめて聞きます
> - consistency の後に会話の文脈が閾値を超えていたら、implementation に入らずに `/clear` を案内して止まります（hook `context-guard.sh`）
> - 破線の `plan_repair` は implementation 中に計画誤りが見つかったときだけ通る内部サイクルです。incremental モードでは consistency の先頭で Impact Analysis（STEP 0）を実行します
> - `--profile=solo` では implementation がグループの並列実装ではなく、タスクを上から順に実装して区切りごとに PR にする流れになります（下の「solo プロファイルの implementation」）

ステージ名は `--from=` の値・`state.json.next_stage`・エージェント名（`stage-<stage>-agent`）・`task_checklist.md` の進捗行で共通です。

| Stage | スキル | 役割 | モデル（cost。quality は下の「モデル構成」） |
|---|---|---|---|
| 1. requirements | `/dev-flow-requirements` | 対話で要件深掘り・曖昧表現リント・用語集整備・REQ-NNN 付与 | Opus |
| 2. spec | `/dev-flow-spec` | テスト/API/インフラ/モックを並列生成（OpenAPI 3.1.0 / Gherkin） | Haiku（子: Sonnet） |
| 3. consistency | `/dev-flow-consistency` | Impact Analysis（incremental のみ）・ID整合性・カバレッジ行列・DAG分類・設計凍結 | Haiku（子: Opus / Sonnet） |
| 4. implementation | `/dev-flow-implementation` | DAG依存解決・並列実装・設計判断の記録・Plan Repair | Sonnet → Opus |
| 5. test | `/dev-flow-test` | 自動モデル昇格でテスト全通過 | Haiku → Sonnet |
| 6. compliance | `/dev-flow-compliance` | カバレッジ行列で機械検証・全体レビュー（束に分けて全行を読む）・完了報告 | Opus |

---

## 使い方

### 基本コマンド

```
/dev-flow 新機能を実装したい                       # kind=feature（既定）
/dev-flow --kind=change "ログインの有効期限を 30 日に"   # 既存機能の要件変更
/dev-flow --kind=fix "退会後もログインできてしまう"      # 不具合修正（要件は変えない）
/dev-flow --kind=refactor "認証ミドルウェアを分割"       # 挙動を変えない内部改善
```

### ヘルプ

```
/dev-flow --help              # 短い使い方（オプション一覧と例）
/dev-flow --man               # 詳しいマニュアル全体
/dev-flow --man profiles      # マニュアルの 1 節だけ（options kinds profiles stages state hooks merge outputs troubleshooting）
```

ヘルプ系のオプションを付けたときはフローを実行せず、state.json も書き換えません。中身は `dev-flow/reference/help.md` と `dev-flow/reference/manual.md` にあります。

### 変更種別（kind）と通るステージ

| kind | requirements | spec | consistency | implementation | test | compliance |
|---|---|---|---|---|---|---|
| `feature` | ● | ● 全文生成 | ● | ● | ● | ● 全 ID |
| `change` | ● 修正モード | ● 差分更新（既存 ID 保持） | ● Impact Analysis | ● 影響グループ | ● | ● 変更 ID |
| `fix` | — | ● 再現 TC 追加 | ● lite | ● 1 グループ | ● | ● 追加 TC |
| `refactor` | — | — | ● lite | ● 1 グループ | ● | ● 全 ID（挙動不変） |

`--kind` を省略すると、実装コードがあるプロジェクトでは起動時に選択肢が出ます。

### 既存プロジェクトへの導入（bootstrap）

dev-flow は REQ / TC / API の ID が振られたドキュメントを差分の基点にします。ドキュメントの無い既存コードには、最初に 1 回だけ `bootstrap` を実行して as-is ドキュメントを逆生成します：

```
/dev-flow --bootstrap                 # リポジトリ全体
/dev-flow --bootstrap "認証まわりだけ"  # 範囲のヒント（300 ファイル超なら対象ディレクトリを聞かれる）
```

生成物: コード棚卸し（`doc/process/inventory.md`）、as-is 要件定義書（`doc/requirements/as-is-*.md`、根拠と confidence 付き）、既存テストを対応付けたテスト定義書（`implemented_by` で実テストを指す）、ルートから逆生成した API 仕様書、IaC からのインフラ仕様書、カバレッジ行列（**テストの無い振る舞い**が一覧になる）。完了後は `state.json` が `completed` で残り、以降の `change` / `fix` / `refactor` がそのまま使えます。`--bootstrap` を付けなくても、実装コードがあって `doc/requirements/` が無ければ起動時に提案されます。

各ステージ完了後に `/dev-flow` を実行するだけで次ステージへ進みます。完了後も `doc/process/state.json` は残り（`next_stage: "completed"`）、技術スタックやドキュメントパスを次の変更が引き継ぎます。

### 特定ステージから開始

```
/dev-flow --from=test
```

| オプション | 開始ステージ |
|---|---|
| `--from=requirements` | 1. requirements（要件定義） |
| `--from=spec` | 2. spec（仕様書生成） |
| `--from=consistency` | 3. consistency（整合性チェック） |
| `--from=implementation` | 4. implementation（並列実装） |
| `--from=test` | 5. test（テスト実行） |
| `--from=compliance` | 6. compliance（準拠チェック） |

`requirements` 以外は `doc/process/state.json` が必要です（`next_stage` を指定した値に書き換えて再開します）。

### ステージを単独実行

```
/dev-flow-requirements    # 要件定義のみ
/dev-flow-spec            # ドキュメント生成のみ
/dev-flow-consistency     # 整合性チェックのみ
/dev-flow-implementation  # 実装のみ
/dev-flow-test            # テストのみ
/dev-flow-compliance      # 準拠チェックのみ
/dev-flow-test-prune      # テストの最適化（代わりの利くテストを洗い出して取り除く。pytest のみ）
```

### 開発モード

| モード | 用途 | 指定方法 |
|---|---|---|
| `full` | 実装コードが無い新規リポジトリでの `feature` | 自動判定 |
| `incremental` | 実装コードがあるプロジェクトでのすべての kind | 自動判定 |

`incremental` モードでは consistency の STEP 0（Impact Analysis）で baseline_commit 以降の変更を分析し、影響範囲のタスクのみを実装します。

### プロジェクトタイプ

`is_gui` / `is_api` / `is_infra` / `is_e2e` は requirements ステージの対話で確定し、`doc/process/state.json` に保存されます。コマンドラインフラグでは指定しません。

---

## 設計思想

### DocDD（ドキュメント駆動開発）

このフローは **DocDD（Document-Driven Development）** の思想に基づいています。

**ドキュメントが唯一の正解であり、実装はドキュメントに従う。**

| ステージ | DocDD における役割 |
|---|---|
| requirements | 実装の前に要件を文書化し、人間のレビューで凍結する |
| spec | 要件定義書からテスト定義書・API仕様書・インフラ仕様書・UIモックを先行生成する |
| consistency | ドキュメント間の矛盾を実装前に解消し、設計を凍結する |
| implementation | 凍結されたドキュメントに従って実装する（ドキュメントの変更は不可） |
| compliance | 実装がドキュメントに準拠しているかを検証する。乖離があれば**実装側を修正する**（ドキュメントは変更しない） |

コードよりドキュメントが先に存在することで、「何を作るか」の認識齟齬を実装前に解消できます。

### ハーネスエンジニアリング

Claude Code のハーネス機能を最大限に活用して、マルチエージェント並列実行と自動エスカレーションを実現しています。

#### 並列ドキュメント生成（spec）

spec ステージのエージェントが writer を**名前付きバックグラウンドサブエージェント**として同時起動し、各 writer の完了通知（最終回答）を受け取るたびに対応する reviewer を起動します。指摘があれば `SendMessage` で同じ名前の writer を再開して修正させます。

Agent Teams（実験的機能、`CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS`）には**依存しません**。すべて標準のサブエージェント機能だけで動作します。

```mermaid
flowchart LR
    PSA(["spec ステージ<br/>quality: オーケストレーター / cost: stage-spec-agent"])
    PSA --> TSW["test-spec-writer<br/>Claude<br/>テスト定義書"]
    PSA --> ASW["api-spec-writer<br/>Claude<br/>API仕様書"]
    PSA --> ISW["infra-spec-writer<br/>Claude<br/>インフラ仕様書"]
    PSA --> MW["mock-writer<br/>Claude<br/>UIモック"]
    TSW -. 完了 .-> TSR["test-spec-reviewer<br/>Codex（read-only）"]
    ASW -. 完了 .-> ASR["api-spec-reviewer<br/>Codex（read-only）"]
    ISW -. 完了 .-> ISR["infra-spec-reviewer<br/>Codex（read-only）"]
    MW -. 完了 .-> MR["mock-reviewer<br/>Codex（read-only）"]
    ASW -. 完了 .-> AFC["api-fact-checker<br/>Claude（WebFetch）"]
    ISW -. 完了 .-> IFC["infra-fact-checker<br/>Claude（WebFetch）"]
    TSR -. changes_requested → SendMessage で再開 .-> TSW
    TSR:::codex
    ASR:::codex
    ISR:::codex
    MR:::codex
    classDef codex stroke:#10a37f,stroke-width:2px
```

writer は Claude（quality: Opus / cost: Sonnet）、reviewer は Codex です。Codex が使えないときは reviewer も Claude で動きます。

API 仕様書とインフラ仕様書には、reviewer と並行して **fact-checker** が付きます。設定名・既定値・上限・フレームワークの挙動など、公式ドキュメントで真偽が決まる記述を `tech_stack` のバージョンの公式ドキュメントと照らし合わせ、食い違いを出典 URL 付きで指摘します（「それらしいが間違っている」記述が implementation や test で見つかって手戻りするのを防ぐため）。照合結果は `doc/process/tech_facts_{api,infra}.md` に蓄積され、同じバージョンの主張は取得し直しません。公式ドキュメントで確かめられなかった主張では差し戻しません。WebFetch を使うので、fact-checker は reviewer のエンジンに関係なく Claude で動きます。

#### 自動モデル昇格（実装・レビュー、cost プロファイル）

quality では最初から Opus で実装するので昇格はありません。cost では初回は Sonnet で実装し、設計レベルの指摘が出たら Opus に昇格、それでも解決不能なら人間にエスカレーションします。

```mermaid
flowchart TD
    Start([初回実装])
    Start --> Sonnet{"Sonnet<br/>最大2回修正"}
    Sonnet -->|通過| Review([レビューへ])
    Sonnet -->|設計レベルの指摘| Opus{"Opus に昇格<br/>最大3回"}
    Opus -->|通過| Review
    Opus -->|解決不能| Human([人間にエスカレーション])
```

#### セッションをまたぐ状態管理

各ステージ完了時に `doc/process/state.json` へ状態を保存し、次回の `/dev-flow` 実行時に自動復元します。`harness` セクションに再現性メタデータ（ステージ履歴・深度制限）を記録して無限ループを防止します。

#### Progressive disclosure

各 SKILL.md は 500 行以下に保ち、長大なリファレンス（Plan Repair 詳細手順・プロンプト注入仕様・復旧手順など）は `reference/*.md` に分離して必要時のみ読み込みます。

#### Claude Code スキルのベストプラクティスへの準拠

| 項目 | 対応 |
|---|---|
| `description` は主要ユースケース + いつ使うか | 全スキル |
| `disable-model-invocation: true` | 全スキル。コミット・PR・自動マージまで行う副作用の大きいワークフローなので、起動は人間の `/dev-flow` に限定（各ステージの単独実行 `/dev-flow-spec` 等も人間のみ） |
| `argument-hint` | `/dev-flow` の補完に `[--kind=…] [--from=…] [--bootstrap] [--dry-run] タスク説明` を表示 |
| 動的コンテキスト注入（```` ```! ````） | `/dev-flow` 起動時に下流スキルの存在・`state.json`・ステージ進捗・実装コードの有無・hooks 登録状況をシェルで評価して埋め込む。Haiku に Bash で確認させる工程を削減 |
| `paths` は使わない | `state.json` を触るたびにステージスキルが自動ロードされる誤用を除去 |
| 「効かなければ hooks で決定的に強制」 | `dev-flow/hooks/` |

---

## 主要機能

### トレーサビリティ

#### ID 体系

ドキュメント間の整合性を ID で管理します。

| 種別 | フォーマット | 例 | 用途 |
|---|---|---|---|
| 要件 | `REQ-NNN` | `REQ-001` | 要件定義書の frontmatter |
| テストケース | `TC-NNN` | `TC-001` | テスト定義書の frontmatter |
| API エンドポイント | `API-NNN` | `API-001` | API 仕様書の frontmatter |
| インフラリソース | `INFRA-NNN` | `INFRA-001` | インフラ仕様書の frontmatter |

テスト定義書・API 仕様書の frontmatter に `covers: [REQ-NNN]` を記載することで、どの要件がどのドキュメントでカバーされているかを機械的に追跡できます。コミットメッセージにも `Implements: REQ-001, API-001` / `Tests: TC-001, TC-002` フッターを付与して、コード変更との紐付けを維持します。

#### カバレッジ行列

consistency の STEP 3 で `doc/process/coverage_matrix.md` を自動生成します。

```markdown
| 要件ID | 要件タイトル | テストID | API/エンドポイント | 実装タスク |
|---|---|---|---|---|
| REQ-001 | ユーザー認証 | TC-001, TC-002 | API-001 (POST /auth/login) | （チェックリスト生成後に補完） |
| REQ-003 | ログアウト | ❌ 未カバー | ❌ | ❌ |
```

未カバー要件が検出された場合は人間に判断を求め、spec に戻るかテスト追加・除外範囲として記録するかを選択できます。compliance の STEP 1 では、この行列を使って TC-NNN の実装存在・API-NNN のルート定義を機械的に検証します。

#### 機械可読フォーマット

| ドキュメント種別 | フォーマット |
|---|---|
| API 仕様書 | OpenAPI 3.1.0（`x-req-id` / `x-api-id` vendor extension で REQ/API ID を付与） |
| テスト定義書 | Gherkin Given-When-Then 形式 |
| 要件定義書 | 曖昧表現リント済み + `_glossary.md` に専門用語を定義 |

### チーム分離 & DAG 依存実行

consistency でタスクを影響範囲に基づいて自動分類し、implementation で必要なチームのみ起動することで、不要なエージェント実行を防ぎます。

#### タスク分類ルール

| チーム種別 | 判定基準 | 例 | 起動エージェント |
|---|---|---|---|
| **Infra** | インフラのみ変更 | EC2 インスタンスタイプ変更、S3 バケット追加 | Infra Dev/QA のみ |
| **App** | アプリのみ変更 | API エンドポイント追加、UI コンポーネント変更 | App Dev/QA のみ |
| **Cross** | インフラ・アプリ両方に影響 | 環境変数追加、新規データベース追加 | Infra Dev → Infra QA → App Dev → App QA を順次 |

#### DAG 依存実行

チェックリストの各グループに `depends_on` フィールドを設定することで、グループ間の依存関係を宣言的に管理します。`depends_on` が空のグループは即時並列実行、依存先が完了したグループは順次解放されます。依存先のレビューが承認されて PR を作った時点で後続グループを**先行開始**し（依存先の CI〜マージを待たない）、後続の PR は依存先がすべてマージされてから作ります。

```mermaid
flowchart TD
    Start([git worktree でブランチ分離])

    subgraph G1["グループ 1 — Infra / depends_on: [] / 即時実行"]
        direction LR
        G1Dev["dev/infra-group-1"]
        G1QA["qa/infra-group-1"]
    end

    subgraph G2["グループ 2 — App / depends_on: [] / 即時実行"]
        direction LR
        G2Dev["dev/app-group-2"]
        G2QA["qa/app-group-2"]
    end

    subgraph G3["グループ 3 — Cross / depends_on: [group-1] / 順次"]
        direction TB
        G3IDev["dev/infra-group-3"] --> G3IQA["qa/infra-group-3"]
        G3IQA --> G3ADev["dev/app-group-3"]
        G3ADev --> G3AQA["qa/app-group-3"]
    end

    Start --> G1
    Start --> G2
    G1 -- "group-1 の PR 作成後に先行開始<br/>（group-3 の PR は group-1 のマージ後）" --> G3

    G1 --> Merge([完了グループから順次マージ])
    G2 --> Merge
    G3 --> Merge
```

各グループの中は、下の「レビュアーは Codex で動かす」の図のとおり、Claude が実装して Codex がレビューします。

### 実装の信頼性

#### Plan Repair フロー

implementation 中にエージェントが「計画誤り」を検出した場合（依存関係の発見・グループ分けの誤り等）、`plan_repair_needed` ブロッカーを返します。オーケストレーターは人間に修正方針を確認してから `plan_repair` ステージ（consistency の mini モード）を実行し、未着手グループのみチェックリストを更新します。同一フロー内で最大3回まで自動修正し、上限到達後は人間にエスカレーションします。

#### 構造化通知スキーマ

実装・QA エージェントは以下の JSON で完了・ブロッカーを報告します。`uncertainty_points` が1件以上ある場合は `needs_human_review: true` とし、レビュアーが 1 件ずつ判定します（要件の解釈が要るものだけ人間に確認します）。

```json
{
  "agent": "dev-implementer-app-group-1",
  "status": "completed",
  "result": { "changed_files": 5, "commits": ["abc1234"] },
  "confidence": 0.85,
  "uncertainty_points": [
    {
      "topic": "キャッシュの無効化タイミング",
      "reason": "要件に明示なし",
      "alternatives_considered": ["書き込み時", "TTL切れ時"],
      "chosen": "書き込み時",
      "rationale": "一貫性を優先"
    }
  ],
  "needs_human_review": false,
  "blockers": []
}
```

#### 言語・フレームワーク別の規約とレビューチェックリスト

`dev-flow-implementation/reference/conventions/` に Go / Python / TypeScript / React / Next.js / PHP / Laravel / シェルの規約を置き、`tech_stack` から言語 → フレームワーク → `doc/conventions.md`（プロジェクト固有、最優先）の順に選んで注入します。各ファイルは公式ドキュメントの出典と検証済みバージョンを持ち、バージョンで変わる項目（Next.js のキャッシュ既定値や `await params`、Laravel 11 の骨格変更など）には `[version-sensitive]`、公式ではない推奨には `[opinion]` の印があります。プロジェクトの実バージョンが違う場合は、implementation の前に公式ドキュメントを WebFetch して差分を `doc/process/conventions_verified.md` に書き出し（バージョンが変わるまでキャッシュ）、規約ファイルより優先して注入します。言語横断の `maintainability.md`（車輪の再発明をしない・業務ルールの重複を作らない・ドメインごとの独立・循環依存なし。`maint/*`）と `testing.md` は常に注入され、テストの削除・スキップ禁止（`test/no-delete` / `test/no-skip` は blocker、PR マージ時に hook が diff から検出）、公開関数ごとの異常系必須、`if` / `switch` / 早期 return の分岐ごとの TC（`test/branch-coverage`、Dev レビューでも照合）、分岐カバレッジの閾値ゲート（既定 80%、`doc/conventions.md` で変更）、書いた本人によるミューテーション確認（テストごとに実装を 1 か所壊して落ちることを確かめる。`test/mutation-checked`）を定めます。implementer には「書き方」、reviewer には「レビューチェックリスト」（ルール ID + 重大度 + 確認方法）が渡り、レビュー結果は `{severity, rule, file, line, problem, fix}` の JSON で返ります。blocker / major は修正必須、minor は記録のみ。同じ `rule` が 3 回出たら memory に保存して次回から冒頭に注入します。lint / format / 型検査の終了コードは完了 JSON に必須で、0 以外はレビューに進みません。既存プロジェクトでは bootstrap が `doc/conventions.md` の草案をコードから起こします。

#### レビュアー独立性

レビュアーエージェントにはプロンプトで「ファイルの編集・作成は禁止、指摘は最終回答で返す」を明示し、実装コードを直接書き換えさせません。指摘のみを行い、修正は実装エージェントが担当します（現行の Agent ツールにはツール制限パラメータが無いため、プロンプトで統制します）。

- **Dev レビュアー（懐疑的観点）**: セキュリティホール・新人可読性・アーキテクチャ
- **QA レビュアー（素朴質問観点）**: 理解できない点・テストの意図が不明な点のみ指摘

#### レビュアーは Codex で動かす

レビュアー（spec の reviewer 4 種と implementation の Dev / QA レビュー）は、[Codex CLI](https://github.com/openai/codex) にログイン済みなら `codex exec` で動かし、そうでなければ Claude のサブエージェントで動かします（`--reviewer=claude` で常に Claude）。書き手（Claude）と系統の違うモデルに見させて見落としが重ならないようにするのと、Opus を往復ごとに起動していたレビューのトークンを減らすのが目的です。

1 グループの中の流れ（App グループの例。Codex が使えないとき・`--reviewer=claude` のときは、レビューも最初から Claude で動きます）:

```mermaid
flowchart TD
    subgraph Impl["実装（Claude。worktree を分けて並列）"]
        direction LR
        Dev["Dev implementer<br/>dev/app-group-N"]
        QA["QA implementer<br/>qa/app-group-N"]
    end
    IC["統合検証（レビューと並行）<br/>int worktree で Dev と QA を合わせてテスト・独立ミューテーション"]
    subgraph Rev["レビュー（Codex。Dev と QA を同時に）"]
        direction LR
        DR["Dev レビュー<br/>懐疑的観点"]
        QR["QA レビュー<br/>素朴質問観点"]
    end
    RevC["Claude でレビュー"]
    MT["生き残った変異の仕分け<br/>Codex（生き残りがあるときだけ・1 グループ 2 回まで）"]
    Judge{"blocker / major<br/>はある？"}
    Fix["同じ implementer が修正<br/>最大 3 回"]
    PR(["PR 作成 → 条件付き自動マージ"])

    Impl --> IC
    Impl --> Rev
    IC -. 独立ミューテーションで生き残り .-> MT --> Judge
    IC --> Judge
    Rev --> Judge
    Rev -. "失敗・タイムアウト（そのレビューだけ）" .-> RevC --> Judge
    Judge -->|"ある（findings を JSON のまま渡す）"| Fix
    Fix -->|再レビューと統合検証をやり直す| Rev
    Judge -->|"ない（最後の修正より後の統合検証も通過）"| PR
    Rev:::codex
    MT:::codex
    classDef codex stroke:#10a37f,stroke-width:2px
```

- `dev-flow/codex/review.sh` が、レビュアープロンプトに Codex 向けの読み替え（`codex/preamble-*.md`）を付け、出力を JSON スキーマ（`codex/schema-*.json`）で固定して起動します。spec の reviewer は read-only、implementation のレビューは worktree の中だけ書ける sandbox（テスト・lint を実行できる）で動きます
- sandbox では `.git` に書けないので、ミューテーションの再現で壊したファイルは `cp` で戻させ、戻し忘れは `review.sh wait` が `git checkout` で戻して `restored_files` に記録します
- 実装・writer・test runner は codex にしません。dev-flow の hook（テストの改変禁止・テストコードのリントなど）は Claude Code の Write / Edit にしか効かないためです
- codex が失敗・タイムアウトしたら、そのレビューだけ Claude でやり直します。詳しくは `dev-flow/reference/codex-review.md`
- モデルは Codex の既定（2026-10 時点で GPT-6.1-Sol）を推論 `high` で使います。`DEV_FLOW_CODEX_MODEL` / `DEV_FLOW_CODEX_EFFORT` で変えられます

導入前に、sandbox プロジェクトの同じ差分（PATCH エンドポイント追加の Dev 実装）を同じプロンプトで比べました。Codex は、元の run で Opus が major として挙げた 2 件（関数の複雑度の超過・SQL の重複）を major として挙げて差し戻しました。同じ差分を Opus に 2 回レビューさせると、どちらも承認し、この 2 件は見逃すか minor に下げていました。所要時間は Codex が約 5 分、Opus が約 1 分です。細かい設計上の気づきは Opus のほうが多く出しました。

#### solo プロファイルの implementation

`--profile=solo` では implementer もレビュアーのサブエージェントも起動せず、オーケストレーターがチェックリストのタスクを上から順に実装します。Dev と QA の独立の代わりにタスクごとに仕様テストを先にコミットし、エージェントが決めた区切りごとに Codex が 1 回レビューして PR にします（`dev-flow-implementation/reference/solo.md`）。

```mermaid
flowchart TD
    Seg(["区切りを始める<br/>dev/seg-K を切る"])
    Task["次のタスク（上から順）"]
    Red["TC の仕様テストを先にコミット<br/>（実装が無いので落ちることを確認）"]
    Green["実装して全テストを通す<br/>（テストは実装に合わせない）"]
    Cut{"ここで区切る？<br/>600 行超・Infra→App の境目・<br/>機能が通った・残りなし など"}
    Finish["区切りを仕上げる<br/>全テスト・カバレッジ・ミューテーション・<br/>test-drift.sh・セルフレビュー"]
    Rev["レビュー（Codex で 1 回）<br/>reviewer-solo = Dev + QA の観点"]
    Fix["自分で直す<br/>最大 3 回"]
    PR(["PR 作成 → 条件付き自動マージ"])
    CTX{"文脈が大きすぎる？"}
    Stop(["/clear して /dev-flow で再開"])

    Seg --> Task --> Red --> Green --> Cut
    Cut -->|いいえ| Task
    Cut -->|はい| Finish --> Rev
    Rev -->|changes_requested| Fix --> Finish
    Rev -->|approved| PR --> CTX
    CTX -->|いいえ・タスクが残る| Seg
    CTX -->|はい| Stop
    Rev:::codex
    classDef codex stroke:#10a37f,stroke-width:2px
```

グループの並列・先行開始が無いので、タスクの多い run は quality より時間がかかることがあります。

#### memory 注入

過去のレビューで3回以上繰り返された指摘パターンや、人間によるマージ後修正を Claude memory に保存します。次回フロー実行時、エージェント起動前にそのパターンをプロンプトに注入することで、同じ指摘の再発を防ぎます。

---

## リファレンス

### スキル構成

```
dev-flow-skills/
├── agents/                         # cost プロファイルのステージエージェント定義（stage-*-agent.md。setup.sh が ~/.claude/agents/ にリンク）
├── dev-flow/                       # メインオーケストレーター
│   ├── SKILL.md                    # 状態管理・ステージ遷移（判断と手順の骨格だけ）
│   ├── reference/
│   │   ├── profiles.md             # quality / cost の役割ごとのモデル・待ち時間
│   │   ├── solo.md                 # solo プロファイル（1 つのエージェントで通す）のステージごとの読み替え
│   │   ├── cost-mode.md            # cost でのステージエージェント起動（対応表・起動テンプレート・Plan Repair）
│   │   ├── hooks-and-merge.md      # hook 一覧・PR マージの分担・自動マージ条件
│   │   ├── help.md / manual.md     # --help / --man の表示内容
│   │   ├── codex-review.md         # レビュアーを Codex で動かす手順（エンジンの選び方・起動と待ち方・失敗時）
│   │   └── state-schema.md ほか    # state.json スキーマ・ハング対策・エスカレーション・エラー対処
│   ├── codex/                      # レビュアーを Codex CLI で動かすラッパー（review.sh・前置き・出力スキーマ）
│   └── hooks/                      # 決定的検証（起動前チェック・状態同期・PR マージガード）
├── dev-flow-bootstrap/             # 0. bootstrap（既存プロジェクト導入・1 回だけ）
│   ├── SKILL.md
│   └── prompts/                    # inventory / as-is-requirements / as-is-test-spec / as-is-api-spec / as-is-infra-spec / assign-ids
├── dev-flow-requirements/          # 1. requirements
│   └── SKILL.md                    # 要件定義・曖昧表現リント・用語集生成
├── dev-flow-spec/                  # 2. spec
│   ├── SKILL.md                    # ドキュメント並列生成オーケストレーター
│   └── prompts/
│       ├── test-spec-writer.md     # テスト定義書（Gherkin形式）
│       ├── test-spec-reviewer.md   # テスト定義書レビュー
│       ├── api-spec-writer.md      # API仕様書（OpenAPI 3.1.0）
│       ├── api-spec-reviewer.md    # API仕様書レビュー
│       ├── infra-spec-writer.md    # インフラ仕様書
│       ├── infra-spec-reviewer.md  # インフラ仕様書レビュー
│       ├── tech-fact-checker.md    # API・インフラ仕様書の公式ドキュメント照合
│       ├── mock-writer.md          # UIモック（HTML）
│       └── mock-reviewer.md        # UIモックレビュー
├── dev-flow-consistency/           # 3. consistency（+ plan_repair）
│   ├── SKILL.md                    # ID整合性・カバレッジ行列・Impact Analysis
│   └── prompts/
│       ├── consistency-check.md    # ドキュメント整合性チェック
│       ├── checklist-writer.md     # タスクチェックリスト（DAG依存付き）
│       └── spec-cache-writer.md    # スペックキャッシュ生成
├── dev-flow-implementation/        # 4. implementation
│   ├── SKILL.md                    # 実装オーケストレーター
│   ├── reference/
│   │   ├── solo.md                 # solo プロファイルの implementation（順に実装・区切りごとに PR・チェックリストの形）
│   │   ├── plan-repair.md          # Plan Repair フロー詳細手順
│   │   ├── recovery.md             # state.json とリモートの乖離からの復旧
│   │   ├── integration-check.md    # STEP C.5 Dev + QA 統合検証の手順
│   │   ├── merge-ops.md            # STEP G マージ運用（順序・UNKNOWN・deny 理由の分類）
│   │   ├── doc-issues.md           # ドキュメント誤りの集約・判断の 3 択・doc-fix フロー
│   │   ├── conventions/            # 規約とレビューチェックリスト（testing / maintainability は常時、go / python / typescript / react / nextjs / php / laravel / shell は tech_stack で選択）
│   │   └── agent-prompt-injection.md  # 規約ファイルの選び方・memory注入・ガードレール・昇格通知
│   ├── scripts/
│   │   ├── ensure-worktree.sh      # STEP A worktree 作成と依存物・.env の準備
│   │   ├── mutate-diff.py          # STEP C.5 独立ミューテーション（変更行に道具が変異を入れる）
│   │   ├── repeat-bypass.sh        # STEP D もぐら叩きの検知（確かめた迂回が同じ部品で続いたか）
│   │   └── test-drift.sh           # solo: 実装の後でテストの期待値を書き換えたコミットの洗い出し
│   └── prompts/                    # エージェントプロンプト（{TEAM} で App / Infra を切り替える）
│       ├── dev.md                  # Dev implementer（App / Infra 共通。設計判断の記録・JSON通知）
│       ├── qa.md                   # QA implementer（App / Infra 共通。JSON通知）
│       ├── reviewer-dev.md         # Dev レビュアー（懐疑的レビュー・差分中心）
│       ├── reviewer-solo.md        # solo の区切りのレビュアー（Dev / QA の観点を連結して読み替える）
│       ├── reviewer-qa.md          # QA レビュアー（素朴な質問・TC 網羅）
│       └── reviewer-mutants.md     # 統合検証で生き残った変異の仕分け
├── dev-flow-test/                  # 5. test
├── dev-flow-test-prune/            # テストの最適化（compliance が勧めたときに人間が起動）
│   └── SKILL.md                    # テスト実行・モデル昇格
├── dev-flow-compliance/            # 6. compliance
│   └── SKILL.md                    # カバレッジ行列検証・準拠チェック
├── tests/
│   ├── hooks/                      # hooks のスモークテスト（bash tests/hooks/run.sh）
│   ├── metrics/                    # flow-metrics.py のテスト
│   └── mutation/                   # mutate-diff.py（独立ミューテーション）のテスト
├── tools/
│   └── flow-metrics.py             # run の所要時間をステージ・役割・グループごとに集計する
├── evals/                          # スキル本体の評価（fixture + 採点器 + claude -p ランナー）。evals/README.md 参照
└── setup.sh                        # シンボリックリンク作成・hooks 登録スクリプト
```

### モデル構成

役割ごとの正本は `dev-flow/reference/profiles.md`。

| ステージ | スキル | quality（既定） | cost（`--profile=cost`） |
|---|---|---|---|
| オーケストレーター | dev-flow | Opus | Opus（起動と受け渡しだけ） |
| ステージの実行者 | 全ステージ | オーケストレーターが直接実行 | `stage-*-agent`（requirements / compliance / bootstrap は Opus、他は Haiku） |
| bootstrap | dev-flow-bootstrap | 子も Opus | 棚卸し・仕様書逆生成の子: Sonnet |
| requirements | dev-flow-requirements | Opus | Opus |
| spec | dev-flow-spec | writer: Opus / reviewer: Codex（使えなければ Opus）/ fact-checker: Opus | writer: Sonnet / reviewer: Codex（使えなければ Sonnet）/ fact-checker: Sonnet |
| consistency STEP 0 Impact Analysis | dev-flow-consistency | Opus | Sonnet |
| consistency | dev-flow-consistency | 子: Opus | 整合性チェック子: Opus / writer 子: Sonnet |
| implementation 実装 | dev-flow-implementation | Opus（昇格なし） | Sonnet → Opus（自動昇格） |
| implementation レビュー | dev-flow-implementation | Codex（使えなければ Opus）。Dev と QA を同時に | Codex（Dev と QA を同時に。使えなければ Opus で Dev → QA の直列） |
| test | dev-flow-test | Opus（最大 5 回） | Haiku → Sonnet（自動昇格） |
| compliance | dev-flow-compliance | Opus | Opus |

solo（`--profile=solo`）はオーケストレーター（Opus）だけで動き、上の子を起動しない。レビュー（spec・区切りごと）と全体レビューの読み手は Codex（使えなければ spec は自分で見直し、implementation は Opus のレビュアーを 1 つ、全体レビューは飛ばす）。

### 生成物一覧

フロー完了後に以下のファイルが生成されます。

```
{プロジェクトルート}/
├── doc/
│   ├── requirements/
│   │   ├── *.md                    # 要件定義書（REQ-NNN ID付き）
│   │   └── _glossary.md            # 用語集
│   ├── test-spec/                  # テスト定義書（TC-NNN・Gherkin形式）
│   ├── api-spec/                   # API仕様書（API-NNN・OpenAPI 3.1.0）
│   ├── infra-spec/                 # インフラ仕様書（INFRA-NNN）
│   ├── mock/                       # UIモック（*.html）
│   └── internal/
│       ├── shared_components.md    # 共通部品の台帳（横断的な関心事と正本の部品。SC-NN）
│       └── spec_cache.md           # スペックキャッシュ（実装エージェント向け）
└── doc/process/
    ├── state.json                  # フロー状態（セッション再開用）
    ├── task_checklist.md           # タスクチェックリスト（DAG依存付き）
    ├── whole-review/               # 全体レビューの結果（report.md・result.json。compliance が作る）
    ├── flow.log                    # hooks が記録する時系列イベントログ
    ├── coverage_matrix.md          # カバレッジ行列（REQ × TC × API）
    ├── plan_repair_log.md          # Plan Repair 履歴
    ├── decisions/
    │   └── implementation-*.md     # 実装で決めた設計判断（ADR 形式）
    └── escalation_*.md             # エスカレーション報告（発生時のみ）
```

### run の所要時間を測る

スキルを変えたときに効果を数字で比べるため、終わった run を集計できます。読むのは `state.json` の `harness.stage_history`・`~/.claude/projects/` のサブエージェントの transcript・`doc/process/reviews/*.json` だけで、プロンプトやツールの引数は出しません。

```bash
python3 tools/flow-metrics.py ~/project/dev-flow-sandbox-api          # Markdown の表
python3 tools/flow-metrics.py ~/project/dev-flow-sandbox-api --json   # 比較用に保存する
```

出すもの: 経過時間・エージェントの作業時間・人間待ち（ステージ実行の合間）と止まった回数、ステージごとの時間、役割（stage / implementer-dev / implementer-qa / reviewer / writer / checker / test-runner）ごとの数・合計・最長・出力トークン・実際のモデル ID、メインの会話で使われたモデル ID、グループごとの役割別の最長時間、レビューごとの往復回数とエンジン。

`state.json` の `stage_history` は run ごとに作り直され、`reviews/` と `results/` は git で追跡しないので、run をまたいだ比較には台帳を使います。implementation がグループを終えるたびに `doc/process/metrics/review-ledger.jsonl`（git で追跡）へレビューと完了 JSON の要点を 1 行ずつ残します。

```bash
python3 tools/flow-metrics.py --ledger ~/project/a ~/project/b         # 複数プロジェクトの台帳をまとめて集計
```

出すもの: レビューのエンジンごとの 1 回目の差し戻し率と重大な指摘の数（うち規約外・実行で確認したもの）、往復回数の分布、重大な指摘の系統と多い rule、implementer の自己申告（ミューテーション・セルフレビュー）とレビュアーが見つけたテストの弱さの件数。

`stage_history` は run ごとに作り直されるので、集計できるのは最後の run だけです。比べたい run は終わるたびに `--json` を保存してください。codex のレビューはサブエージェントではないので、時間には入らず往復回数だけ数えます。

---

## Hook 連携

オーケストレーターがプロンプトの指示（LLM の判断）で行っていた検証・記録・同期のうち、機械的に判定できるものを Claude Code の hooks に移しています。スクリプトは `dev-flow/hooks/` にあり、`setup.sh` が `~/.claude/settings.json` に登録します。

**なぜ hook をスキルの frontmatter（`hooks:`）に移さないか:** スキルの frontmatter に書いた hook は、そのスキルを実行しているメインの会話のツール呼び出しでしか動かず、スキルから起動したサブエージェントのツール呼び出しでは動かない（2026-10-08 に実測。サブエージェントの Bash は実行されたが hook は発火しなかった）。dev-flow の検査（writer に対する `doc-validate`、implementer に対する `test-lint`、test runner に対する `test-stage-guard`、cost の `stage-implementation-agent` に対する `pr-merge-guard`）はサブエージェントの中で効かないと意味がないので、`settings.json` に登録したままにしている。`settings.json` の hook はサブエージェント内でも動く。

| タイミング | 自動で行うこと |
|---|---|
| `stage-*-agent` 起動前 | プランモードでないこと・下流スキルの存在・`state.json` の妥当性・階層深さ・ステージとエージェントの対応・同一ステージの再実行回数を検証。違反時は起動を止める |
| `state.json` 書き込み後 | JSON 検証・`next_stage` / `kind` の値域検証（違反は差し戻し）、`task_checklist.md` のステージ進捗を同期、`flow.log` に遷移を記録。implementation → test は `verify-remote-state.sh`（PR のマージ・CI・ブランチの同期を確認するスクリプト）が直前に OK でなければ差し戻す |
| テストコード書き込み後 | 静的検証（`test-lint.py`）。skip・assert なし・空テスト・エラー握りつぶし・（シェル）同じ値どうしの比較は差し戻し、sleep / 現在時刻 / 乱数 / tautology・（シェル）`grep -c`・trap の無い復元・IPv4 限定の照合は警告 |
| `doc/{requirements,test-spec,api-spec,infra-spec}/*.md`・`task_checklist.md` 書き込み後 | frontmatter のスキーマ検証（ID 形式・重複・`covers` の REQ 実在・`implemented_by` の関数実在・本文見出し・`status` 値域）。違反は差し戻し。どの `covers` にも無い REQ は警告 |
| `escalation_*.md` 生成後 | `flow.log` に記録。`DEV_FLOW_SLACK_CHANNEL` を設定していれば Slack に通知（未設定なら通信なし） |
| `stage-*-agent` 完了後 | 所要時間を `flow.log` に記録。requirements 完了時は人間確認ゲートを念押し |
| `gh pr merge` 実行前 | 自動マージ条件を検証。`feature/*` 向けの作業ブランチ PR で、CI 全通過・コンフリクトなし・DB 破壊的変更なし・`--merge` 方式のときだけ許可。`main` / `develop` 向けは常に拒否 |
| セッション開始 / 応答完了 | 進行中フローの次ステージとアクションを表示。ブランチが origin より遅れていれば警告 |

dev-flow を使っていないプロジェクト（`doc/process/state.json` がない、`stage-*-agent` を起動しない）では何もしません。詳細・単体テスト方法は [`dev-flow/hooks/README.md`](dev-flow/hooks/README.md) を参照してください。

Slack 通知を有効にするには `~/.claude/settings.json` の `env` に `SLACK_BOT_TOKEN` と `DEV_FLOW_SLACK_CHANNEL`（例: `#dev-flow-alerts`）を設定します。

### implementation の PR マージ（非ブロッキング・条件付き自動マージ）

```
main ← develop ← feature/xxx ← dev/app-group-1, qa/app-group-1, ...
```

implementation は `feature/xxx`（まとめブランチ）上で実行し、各グループの作業ブランチから `feature/xxx` へ PR を作ります。PR 作成後、`gh pr merge <N> --merge` を試行し、hook が次の条件をすべて満たすと判定した場合だけマージされます。

- ベースが `feature/*`（`DEV_FLOW_AUTO_MERGE_BASE_PATTERN` で変更可）で、`state.json` の `base_branch` と一致
- CI チェックがすべて成功（CI の無い PR は対象外）
- コンフリクトなし
- DB の破壊的変更（DROP / TRUNCATE / カラム削除・型変更・リネーム、ORM マイグレーションの remove / rename / alter 系、Terraform の DB リソース削除など）を含まない

条件を満たさない PR は人間がレビュー・マージします。オーケストレーターはマージを待たずに終了し、次に `/dev-flow` を実行したときにマージ済み PR を取り込んで続きを進めます（セッション開始時に待ち PR の一覧が表示されます）。`feature/xxx → develop`、`develop → main` の PR は常に人間がマージします。hooks を導入していない環境では自動マージは行いません。

---

## トラブルシューティング

**進行中の run を捨てて最初からやり直す**

```bash
# tech_stack 等は残したまま、run の状態だけ捨てる
jq '.next_stage = "completed" | del(.implementation_progress)' doc/process/state.json > /tmp/s && mv /tmp/s doc/process/state.json
/dev-flow --kind=feature "..."
```

**特定ステージからやり直す**

```bash
/dev-flow --from=spec   # state.json は残したまま。next_stage を書き換えて再開する
```

**Plan Repair が繰り返し発動する**

`doc/process/plan_repair_log.md` を確認して、根本的なタスク分類の誤りがないかを検討してください。3回上限に達した場合は人間がタスクチェックリストを直接修正して `/dev-flow` を再実行します。

**状態ファイルの場所**

```
{プロジェクトルート}/doc/process/state.json
```
