# dotagents

[![CI](https://github.com/bwkw/dotagents/actions/workflows/ci.yml/badge.svg)](https://github.com/bwkw/dotagents/actions/workflows/ci.yml) · [MIT ライセンス](LICENSE)

Claude Code・Cursor・Codex に、設計・実装・レビュー・検証の進め方を教える個人用のツールキットです。一度インストールすれば、どのリポジトリでも同じように使えます。作業するリポジトリにはファイルを追加しません。

- **短い依頼だけで、仕上げまで進めます。** 「二重送信を直して」と頼むと、再現テスト、修正、自分の差分のレビュー、画面での確認、検査まで続けます。
- **エージェントの「できました」を、実際の検査で確かめます。** エージェントがファイルを編集すると、返答を終える前に軽い検査が自動で実行され、失敗すればその場で修正させます。コミットや PR の前には、`da-verify` がすべての検査を実行します。
- **確認できていないことは「未確認」と報告します。**

## インストール

Git、Bash、[Node.js 24 以上](.node-version)が必要です。macOS と Linux で動作を確認しています。Windows では確認していません。

```bash
git clone https://github.com/bwkw/dotagents ~/private/dotagents
cd ~/private/dotagents
./scripts/setup.sh install --dry-run
./scripts/setup.sh install
```

`--dry-run` は、変更される内容を表示するだけで、何も書き込みません。

続けて、dotagents が利用するほかの作者のスキルをインストールします。不足しているものは `./scripts/setup.sh doctor` で確認できます。

```bash
npx skills@1.7.4 add obra/superpowers -g -a claude-code -a cursor \
  -s writing-plans -s executing-plans -s receiving-code-review -s systematic-debugging \
  -s test-driven-development -s using-git-worktrees -s finishing-a-development-branch \
  -s verification-before-completion -s subagent-driven-development -s requesting-code-review
npx skills@1.7.4 add mattpocock/skills -g -a claude-code -a cursor -s grilling -s research
npx skills@1.7.4 add getsentry/skills -g -a claude-code -a cursor -s find-bugs
```

日本語の推敲に使う `yomiyasu` と、必要に応じて追加するスキルのインストール方法は、[外部スキルの一覧](docs/external-skills.md)にあります。

- **Codex では、初回に `/hooks` を開き、dotagents の hook を信頼する設定にしてください。** 設定するまで自動の検査は動きません。
- `git pull` で更新した後は、`./scripts/setup.sh install` をもう一度実行してください。hook はコピーして使うため、`git pull` だけでは更新されません。
- テレメトリと組み込みスキルの設定を変更したくない場合は、`./scripts/setup.sh install --no-opinions` でインストールします。
- アンインストールするには、`./scripts/setup.sh uninstall` を実行します。
- インストールすると自動で実行されるようになる処理は、[SECURITY.md](SECURITY.md) で説明しています。

## 使い方

エージェントに普段の言葉で依頼すると、内容に合うスキルが自動で選ばれます。スキルを指定したい時は、Claude Code と Cursor では `/da-review`、Codex では `$da-review` のように入力します。

| やりたいこと | スキル | 依頼の例 |
|---|---|---|
| コードの動作や変更の経緯、障害の原因を調べる | `da-investigate` | 「なぜこの条件で通知が飛ばないの？」 |
| 設計を相談する、仕様や計画を書く | `da-plan` | 「承認の差し戻しを設計したい。壁打ちして」 |
| 機能を作る、不具合を直す、テストを追加する | `da-implement` | 「二重送信を直して、PR まで出して」 |
| 設計や PR をレビューする | `da-review` | 「この PR をレビューして」 |
| コミットや PR の前に、すべての検査を実行する | `da-verify` | 「PR を出す前に検証して」 |
| 設計の判断を記録する | `da-adr` | 「この決定を ADR にして」 |
| PR の本文やレビュー依頼を書く | `da-pr` | 「PR の説明を書いて」 |

人事の機能では、`da-plan`・`da-implement`・`da-review` が、国ごとの決まりを集めた業務知識のスキルを先に読みます。労働時間と給与は `x-domain-labor-payroll`、入社・退職・社会保険の手続きは `x-domain-employment-procedures` です。自分の製品で決めていることは `profiles/labor-payroll.md` と `profiles/employment-procedures.md` に「軸・決めていること・読むもの」の表で書きます。どちらも Git の対象外です。

操作の説明動画も作れます。「この機能を CS に説明する動画を作って」のように依頼してください。

### `da-implement` が自動で行うこと

実装や修正を依頼すると、次の作業まで続けて行います。

1. 登録と編集、画面と CSV のように、対になる機能も同じ動作にそろえる
2. 自分の差分を `da-review` でレビューし、確認できた問題を直す
3. 変更した画面を実際に操作し、スクリーンショットを撮る
4. `da-verify` で検査する

PR の作成、画像の添付、CI の確認は、「PR まで出して」と依頼した時だけ行います。PR を作るのは、1 から 4 が終わった後です。サインインが必要な画面では、パスワードの入力をお願いします。マージはしません。詳しくは[仕上げの手順](skills/da-implement/reference/finish.md)を参照してください。

## リポジトリの検査を登録する

lint やテストなど、リポジトリごとの検査コマンドを設定ファイル（プロファイル）に登録すると、エージェントが実行できるようになります。

1. 検査したいリポジトリで「`da-verify` のプロファイルを作って」と依頼します。Git リモートと、そのリポジトリの検査コマンドが入った案が返ってきます。自分で書く場合は、[例](profiles/_example.node-pnpm.json)をコピーし、[書き方](skills/da-verify/reference/profile-authoring.md)に沿って編集します。
2. 案を **dotagents 側**の `~/private/dotagents/profiles/<名前>.json` に保存します。検査するリポジトリに置いても読まれません。
3. `./scripts/gate.sh profile <リポジトリのパス>` を実行します。保存したファイルのパスが表示されれば、登録は完了です。

`profiles/` に追加したファイルは Git の対象外なので、社内のコマンドを書いても公開されません。

登録した検査は `da-verify` が実行します。`"auto": true` を付けた検査は、エージェントがファイルを編集した時にも、返答を終える前に自動で実行されます。質問に答えただけの時は実行されません。

`"auto": true` は、変更したファイルだけの lint のように、数秒で終わる検査に付けてください。テスト全体や、ファイルを書き換える検査には付けないでください。

### 自動の検査と `da-verify` の違い

| | 自動 | `da-verify` を頼んだ時 |
|---|---|---|
| 対象 | 編集したセッションと作業ツリー | リポジトリの全セッションと全 worktree |
| 検査が失敗した時 | エージェントに 1 度だけ修正を続けさせる。それでも失敗するなら、失敗したことを伝えて返答を終え、次の返答の終わりにもう一度検査する。同じ検査が 3 回続けて失敗したら、修正を求めるのをやめる | 同じ |
| 実行する検査 | `"auto": true` を付けたものだけ | すべて。エージェントが実行できない検査は、あなたが実行して結果を伝えるまで完了にならない |
| 検査が終わる時 | 実行した検査がすべて成功すると、次に編集するまで検査しない | `da-verify` が最後に解除する。解除を忘れても、12 時間使わなければ自動で解除される <!-- dotagents:owns 12 時間使わなければ --> |

### 困った時

| 状況 | 対処 |
|---|---|
| 検査が有効になっているか知りたい | `./scripts/gate.sh status <リポジトリのパス>` |
| 今回だけ検査を止めたい | `./scripts/gate.sh disarm <リポジトリのパス>` を実行する。次に編集すると、また有効になる |
| 自動で実行したくない検査がある | その検査から `"auto": true` を消す。どの検査にも付いていなければ、自動では何も実行されない |
| QA の手順書に沿って確かめてほしい | プロファイルの `qa_guide` に、手順書の `SKILL.md` の絶対パスを書く |
| 自動の検査が動いていないようだ | `./scripts/setup.sh status` で hook の状態を、`./scripts/gate.sh profile <リポジトリのパス>` で登録を確認する。どちらも正常なら、`~/.claude/.dotagents-gate/trace.log` に検査しなかった理由が記録されている |

エージェントが `Bash` のコマンドでファイルを書き換えると、変更を検出できず、自動の検査が動かないことがあります。また、Cursor にはエージェントの返答の終了を止める仕組みが無いため、検査に失敗すると、それを知らせるメッセージが次の依頼として自動で送られます。どちらの場合も、コミットや PR の前に `da-verify` を実行してください。ツールごとの違いは[動作の記録](docs/harness-facts.md)にまとめています。

## 複数の作業を無人で進める

1 つのセッションで終わる作業なら、`da-implement` に依頼してください。複数の作業を登録しておき、見ていない間に順に進めたい場合は、別のツール [takt](https://github.com/nrslib/takt/blob/main/docs/README.ja.md) が向いています。takt では、計画・実装・レビュー・修正の順番と停止条件を YAML に書きます。作業ごとに別の作業ツリーが使われます。

takt は既定で Claude のスキルを読みません。`da-*` を使うには [`provider_options.claude.skills.enabled` を `true` にします](https://github.com/nrslib/takt/blob/main/docs/configuration.md#claude-skill-inheritance-skills)。dotagents と組み合わせた動作は、まだ確認していません。

## 関連ドキュメント

- [設計と仕組みの選び方](docs/design.md): dotagents の考え方と構成
- [決定の記録](docs/decisions.md): 採用した方針と、その理由
- [変更する時の手順](CONTRIBUTING.md): dotagents 自体を変更する時に読む
- [スキルのひな型](_template/SKILL.md): スキルを新しく書く時に使う
