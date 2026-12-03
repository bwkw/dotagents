# 完了条件から検証する

設定済みチェックの成功は、そのチェックが確かめた範囲の証拠である。依頼の達成は、依頼の各条件と観測を対応付けて判断する。`da-verify` はチェックの結果と、その対応を併記する。書き方の正本は [完了条件と証拠](../skills/da-verify/reference/acceptance-evidence.md)。

## 固定課題を再実行する

```bash
node scripts/lib/evaluate-gate.mjs --output /tmp/dotagents-proof-001
```

出力先は存在しないディレクトリを指定する。正常版と3つの故障版を、同じ7つの課題へ通す。対象は checkout 内の `scripts/gate.sh` と `hooks/dotagents-verify-gate.sh` だけで、インストール済み hook を編集しない。一時 git リポジトリ・profile・ゲート状態を作り、実スクリプトを実行する。ネットワーク接続も追加依存も不要。

- `report.json` は期待と観測、終了コード、課題ごとの成否、誤通過・誤停止、検出した故障、所要時間、対象と評価器の SHA-256 を持つ。
- `baseline/` と各故障版のディレクトリは、各課題の入力・準備・コマンド・標準出力・標準エラーを持つ。
- `target/` は実際に読んだ正常版のスクリプトと評価器を保持する。作業用の git リポジトリは削除しても証拠は残す。入力版が壊れていても観測結果を残し、非0で終了する。
- 正常版が全課題を満たし、すべての故障を適用できて検出した場合だけ終了0。故障を適用する箇所が変わった時は、検出成功に数えず、評価器の見直しが必要になる。

保存された実物を再評価する場合:

```bash
node /tmp/dotagents-proof-001/target/scripts/lib/evaluate-gate.mjs \
  --output /tmp/dotagents-proof-002
```

別の checkout を同じ課題で比べる場合:

```bash
node scripts/lib/evaluate-gate.mjs --source /path/to/other-checkout \
  --output /tmp/dotagents-proof-other
```

評価器が指定先のスクリプトを実行するため、信頼する checkout だけを対象にする。比較では評価器のハッシュを揃える。ハッシュが違う測定は手順も変わっているので、製品だけの改善と数えない。時間には機械・OS・負荷の差が含まれ、1回の値で速度改善を主張しない。

## 機能と証拠の対応

これは検証マップで、実行済みを示す台帳ではない。各実行の結果は出力先の JSON と検査ログで確認する。

| 利用者の操作・完了条件 | 再実行する入口 | 観測する結果 | この観測で分からないこと |
|---|---|---|---|
| インストール・更新・解除で他人の設定を保つ | `scripts/test-setup.sh` | 隔離した設定ファイルの値・コピー・リンク | 各ホストがその設定を実際にロードしたか |
| 掛けていないセッションを止めない | 固定課題 `unarmed` | exit 0、検査の副作用なし | ホストの hook 呼び出し有無 |
| 掛けたゲートで検査を実行し、正常時に通す | 固定課題 `green` | exit 0、検査が書いたファイル | 機能固有の受け入れ条件 |
| 赤なら終了を止める | 固定課題 `red` | exit 2、検査が書いたファイル | Claude Code・Codex の実アプリが終了を拒否したか |
| 人に頼んだだけの検査を緑にしない | 固定課題 `delegated` | exit 2、委譲したコマンドの副作用なし | 実際の人が行ったチェックの正しさ |
| profile 不一致を検証成功と混同しない | 固定課題 `no-profile` | `checked: false`、`profile: null` | エージェントが報告を正しく解釈したか |
| 変更を受け持つ検査がなければ通さない | 固定課題 `uncovered` | exit 1、`kind: not_checked`、副作用なし | profile の検査内容自体が十分か |
| Cursor の赤で続行を促す | 固定課題 `cursor-red` | 非空の `followup_message`、検査が書いたファイル | Cursor が実際にメッセージを送信・続行したか |
| 再試行上限・期限・worktree の状態を扱う | `scripts/test-verify-gate.sh` | 状態・記録・終了コード | 状態遷移を全順序で網羅した証明 |
| 証拠を後片付け後も読める | `scripts/test-verification-evidence.sh` | 生出力の実在・保存した対象での再実行・上書き拒否 | 長期保存先の管理・閲覧権限 |

**ホスト内での確認は別に行う。** Claude Code・Cursor・Codex それぞれで、スキルが見つかる→呼ばれる→ゲートが掛かる→赤の応答をホストが処理する→修正後に解除される、まで観測して初めて、そのホストでの経路を確認済みとする。ペイロードをCLIで入力した結果だけでは代用しない。実アプリの確認結果と日付は [ハーネスの確認記録](harness-facts.md) に残し、今回の固定課題から確認済みへ更新しない。

## 保守と限界

変更前後の観測とテストの限界は [2026-11-15の比較記録](evaluations/2026-11-15-verification-evidence.md) に残す。

機能・入口・前提が変わったら、影響する行と完了条件を見直し、対応する操作を再実行する。期待と違う動作は、製品の回帰・手順の陳腐化・環境不足に分ける。正しい仕様の根拠なしに期待値を実装へ合わせない。

故障版は「拒否の終了コードを消す」「未検査の変更を受け入れる」「Cursor の応答キーを壊す」の3つに限る。検出できても他の故障を捕まえる証明にはならない。AIレビューの誤検知・見逃し・費用はこの評価では測らない。これまでの指示比較の限界は [レビュー所見の比較記録](evaluations/2026-11-14-review-evidence.md) にある。

## 作業ツリーごとの試行回数を検査する

**性質は「作業ツリー A の失敗で、B の残り試行回数を減らさない」。** 同じゲートを継ぐ A・B の2本、失敗する検査1件、上限3回に絞った。[TLA+ モデル](verification/WorktreeAttempts.tla) の `stored` は保存した回数、`failures` は観測した失敗回数をツリーごとに表す。`Isolated` は「各ツリーのキーで読み出した回数が、そのツリーで起きた失敗回数と等しい」を調べる。

![ゲートは両方の作業ツリーで有効。A だけで失敗した直後の記録は A が 1、B が 0。キーを共有する故障版では B も 1 になる](figures/worktree-isolation.png)

[図の編集元](figures/worktree-isolation.svg)

| 2026-11-28 の観測 | 通常のキー | 2本とも同じキーを返す故障版 |
|---|---|---|
| TLC 2.19（配布版1.7.4）、Java 25、幅優先探索 | 終了0。26状態生成、異なる16状態、探索待ち0 | 終了12、`Isolated` 違反。Aで1回失敗した時点で、Bは失敗0回なのにAの保存値1を読む |
| 実スクリプトを隔離コピーし、実際の linked worktree で A の Stop hook を1回実行 | hook は終了2。`gate.sh status --json` が A=1、B=0 を返し、テスト終了0 | hook は終了2。同じ観測が A=1、B=1 となり、Bの分離を検査する断言でテスト終了1 |

この実行でのモデルの SHA-256 先頭12桁は `2fc68b85e649`。実装側の保存先や失敗時の回数更新が変わったら、対応を読み直してモデルと実装を再検査する。

モデルの `Key` には実装の `gate_worktree_key`、`Fail` には1回の hook の失敗記録が対応する。[ゲートが状態を読む側](../scripts/gate.sh)と[失敗を記録する側](../hooks/dotagents-verify-gate.sh)の一時コピーに同じ故障を入れ、両経路を通した。探索は「失敗の記録が順に完了する」場合に限る。同一ツリーで同時刻に行う書き込み、成功による回数リセット、期限、arm・disarm、ホストによる停止処理はこのモデルの範囲外である。

リポジトリのルートから以下を個別に実行する。TLC は任意の検証依存で、`TLA2TOOLS_JAR` に配布版1.7.4の jar の絶対パスを指定する。一時ディレクトリにコピーすることで、TLC の探索状態を作業ツリーの外に置く。

```bash
node scripts/test-worktree-isolation.mjs
node scripts/test-worktree-isolation.mjs --shared-key

model_dir=$(mktemp -d)
cp docs/verification/WorktreeAttempts.tla docs/verification/*.cfg "$model_dir"
(cd "$model_dir" && java -XX:+UseParallelGC -cp "$TLA2TOOLS_JAR" tlc2.TLC -workers 1 -config Isolated.cfg WorktreeAttempts.tla)
(cd "$model_dir" && java -XX:+UseParallelGC -cp "$TLA2TOOLS_JAR" tlc2.TLC -workers 1 -config Shared.cfg WorktreeAttempts.tla)
```

故障版は失敗理由まで照合する。[実装を通すテスト](../scripts/test-worktree-isolation.mjs)では `B の試行回数を消費した`、[共有キーの設定](verification/Shared.cfg)では `Invariant Isolated is violated` が再現条件になる。TLC が起動できない場合は未実行として扱う。次にモデルを広げる候補は、期限と掛け直しが作業ツリーの状態にどう作用するかである。

### 主作業ツリーと同名の `main`、旧記録の扱い

旧版では主作業ツリーと、Git の管理名が `main` の linked worktree が同じ `wt/main` を使っていた。主作業ツリーだけで1回失敗しても、両方の `status` が1を返した。修正後、新しい状態は主作業ツリーの `primary/` と、linked worktree の `linked/<Git の管理名>/` に分かれる。帰属を特定できる既存の linked worktree は従来の保存先を使い続ける。[保存先を決める処理](../scripts/gate.sh)

旧 `wt/main/` の試行回数、委任結果、判定は原本を残し、現行の集計から外す。`gate.sh status` は「未検証（作業ツリーの帰属不明）」と保存先を表示する。`status --json` の `legacy_unverified` でも同じディレクトリを参照できる。解除後も記録は残る。

この衝突と旧記録の保存は `node scripts/test-worktree-isolation.mjs --linked-main` で再現できる。通常ゲートの `worktree-isolation` も同じケースを実行する。[実際の Git と hook を使う回帰テスト](../scripts/test-worktree-isolation.mjs)
