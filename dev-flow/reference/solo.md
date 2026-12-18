# solo プロファイル（1 つのエージェントで通す）

`/dev-flow --profile=solo …` で選ぶ。オーケストレーター（このセッション）が、ステージだけでなく**ステージの中の作業もすべて自分で行う**。writer・implementer・test runner・全体レビューの読み手を起動しない。独立した目が要るレビューだけを Codex CLI に任せる。

## なぜ分けないのか

quality では、ステージの中で writer・reviewer・fact-checker・Dev / QA の implementer・レビュアー・統合検証・変異の仕分け・test runner・全体レビューの読み手を起動する。2026-12 の incident-triage-investigation の run では、24 グループを終えた時点で implementer の完了 JSON が 48、レビューのファイルが 276 あった（1 グループの 1 層あたり 4〜5 往復）。分けた分だけ次の手間が増えていた。

- 同じ仕様書を Dev・QA・レビュアー・並列の各グループが別々に読む（implementer・レビュアーのツール出力の 3〜4 割）
- QA が実装を見ずに書いたテストと実装の食い違いを、統合検証で見つけて直す往復
- 受け渡しのための仕組み（仕様の切り出し・プロンプトへの注入・完了 JSON の検査・ハングの検知と復旧）
- 1 グループで 2 本以上の PR と、PR ごとの CI とマージ

solo はこれらを捨て、代わりに「テストを先にコミットする」ことと「区切りごとに Codex が 1 回レビューする」ことで、書いた本人の思い込みを減らす。並列で速く終える仕組みも無くなるので、所要時間は quality より延びることがある。

## 共通の約束

- **エージェントを起動しない。** 例外は 2 つだけ: codex が使えないときのレビュアー（`model="opus"`、1 回に 1 つ）と、bootstrap（導入時に 1 回だけ。既存コードを全部読むので quality と同じ手順で動かす）
- **オーケストレーター自身が Opus であること**（quality と同じ確認を STEP 4 の前に行う）
- 下流スキルに「`Agent` で起動する」「`SendMessage` で渡す」「完了通知を待つ」とある箇所は、「そのプロンプト（`prompts/*.md`）を自分の手順として読み、自分で実行する」と読み替える。プロンプトの中の「最終回答で返す」「完了 JSON に書く」は、ステージの判定に自分で使う（書く先のファイルが決まっているものは書く）
- プロンプトのプレースホルダーは置換しなくてよい（自分で読むので、値は state.json から分かる）
- hook は quality と同じく、書き込み・コマンド単位のもの（`state-sync.sh`・`doc-validate.sh`・`test-lint.sh`・`test-stage-guard.sh`・`pr-merge-guard.sh`・`context-guard.sh`）が効く。`pre-agent-check.sh` / `agent-complete.sh` は動かないので、`harness.stage_history` の記録とループ検出は quality と同じく自分で行う
- 仕様書・要件定義書は、作業に要る節を `grep -n` で探して読む。同じ会話で読んだ節は読み直さない
- テスト・lint の出力はファイルに書き、コマンド自身の終了コードと末尾だけを読む（`cmd > /tmp/t.log 2>&1; echo "exit=$?"; tail -n 5 /tmp/t.log`）。`cmd | tail` は失敗しても終了コードが 0 になる

## ステージごとの読み替え

| ステージ | quality で起動するもの | solo |
|---|---|---|
| bootstrap | 棚卸し・逆生成の writer | quality と同じ（例外） |
| requirements | なし | 同じ |
| spec | writer（4 種）・reviewer・fact-checker | 下の「spec」 |
| consistency | Impact Analysis・整合性チェック・checklist-writer・spec-cache-writer | 下の「consistency」 |
| implementation | implementer・レビュアーなど | `dev-flow-implementation/reference/solo.md` |
| test | test runner | 下の「test」 |
| compliance | 準拠チェック・全体レビューの読み手とまとめ役 | 下の「compliance」 |

### spec

- **writer**: 起動条件を満たす writer のプロンプト（`prompts/*-writer.md`）を順に自分で実行し、文書を書く。順番はテスト定義書 → API 仕様書 → インフラ仕様書 → モック（後の文書が前の文書の ID を参照するため）
- **reviewer**: 文書を書き終えるたびに、quality と同じく codex で動かす（`codex-review.md`、種別 `spec`）。codex は別のプロセスなので、待っている間に次の文書を書いてよい（spec のレビューは read-only で、作業ディレクトリを戻さない）。指摘は自分で直し、同じ reviewer をもう一度動かす（上限は SKILL.md のとおり）
- **codex が使えないとき**: reviewer のプロンプトの観点で自分で見直し、結果を同じ形の JSON で `doc/process/reviews/spec-{reviewer name}-r1.json` に書く（`"engine": "self"`）。自分で見直すのは 1 回だけにして、人間の spec レビュー（feature / change）に任せる
- **fact-checker**: `prompts/tech-fact-checker.md` の手順を自分で行う（WebFetch / WebSearch が使えるとき）。使えなければ `{FACTS_PATH}` に「未照合（理由）」と書き、spec レビューで人間に伝える

### consistency

- STEP 0（Impact Analysis）と STEP 2（整合性チェック）は、プロンプトの手順を自分で行う。小さい change で 2 つをまとめる記述はそのまま当てはまる
- STEP 4 のチェックリストは、`prompts/checklist-writer.md` を読んだうえで、「タスクチェックリストフォーマット」「グループの大きさの上限」「グループ間依存DAG」の代わりに `dev-flow-implementation/reference/solo.md`「チェックリストの形」で書く（グループと `depends_on` を作らない）。共通部品の台帳（`doc/internal/shared_components.md`）は作る
- **スペックキャッシュ（`spec_cache.md`）は作らない。** implementer に配るための要約で、solo では読む人がいない
- `lite`（fix / refactor）は、タスクが 1〜数件の一覧になる。`mini`（plan_repair）は `[x]` でも `segment_tasks` でもないタスク（保留中のものを含む）だけを作り直す

### test

- test runner を起動せず、`dev-flow-test/SKILL.md` の quality の手順（`test-runner-opus` のプロンプト）を自分で行う。上限も同じ（最大 5 回、続けて進展が無ければ 2 回で打ち切り）
- test ステージではテストコード・テスト定義書を書き換えられない（hook `test-stage-guard.sh`）。solo でも同じ

### compliance

- STEP 2（ドキュメント準拠チェック）はプロンプトの手順を自分で行う
- STEP 2.5（全体レビュー）の**読み手は codex** で動かす。束ごとに `prompts/whole-review-reader.md` を置換して `doc/process/reviews/prompts/whole-reader-{N}.md` に書き、`~/.claude/skills/dev-flow/codex/review.sh start whole {メインの作業ディレクトリ} {プロンプト} doc/process/reviews/whole/reader-{N}.json` を全束ぶん続けて起動してから、順に `wait` する（read-only なので並べて動かしてよい）。1 束約 25 万トークンを自分の会話に入れないため
- **まとめ役は自分**: `prompts/whole-review-merger.md` の手順を自分で行う（読み手の JSON は指摘と棚卸しだけなので、全部読んでも小さい）。重大な指摘はコードを読んで `confirmed` / `refuted` / `unverified` を決める
- codex が使えないときは全体レビューを飛ばし、完了報告の「全体レビュー」に「対象外（solo・codex なし）」と書く（自分で全行を読むと文脈が持たない）
- いつやるか（kind による）は quality の列に従う。ただし change / refactor の「3 グループ以上」は「区切り 2 つ以上」と読む

## 分かっている限界

- **テストを先に書いたことは、履歴とレビューでしか確かめられない。** `test-drift.sh` はコミットの順序・テストのコミットへの実装の混入・実装の後の書き換え（削除行のあるもの）を出すが、履歴を書き換えて順序を後から整えたものや、追記だけで assert を無効にする書き換え（assert の前の `return` など）は見抜けない。後者はレビュアーが差分で見る。quality の「QA が実装を見ずに書く」ほどの独立性は無い
- **並列で速く終える仕組みが無い。** グループの並列・先行開始が無いので、タスクが多い run は quality より時間がかかることがある
- **会話が長くなる。** 区切りの後の文脈の確認で止まる回数が quality より増えることがある

## 待ち時間とハング

solo ではサブエージェントのハング検知（profiles.md「待ち時間とハング検知」）は使わない。codex のレビューは `review.sh` の上限（`DEV_FLOW_CODEX_TIMEOUT`）で打ち切られる。

## 文脈

すべての作業が 1 つの会話に入るので、quality より文脈が早く大きくなる。implementation では区切りの後に `doc/process/.context_status` を見て、`over=1` なら `/clear` を案内して止まる（`dev-flow-implementation/reference/solo.md`「文脈」）。ほかのステージの終わりの扱い（consistency の後に `over=1` なら止まる）は SKILL.md STEP 5 のとおり。
