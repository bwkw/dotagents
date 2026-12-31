# dotagents

[![CI](https://github.com/bwkw/dotagents/actions/workflows/ci.yml/badge.svg)](https://github.com/bwkw/dotagents/actions/workflows/ci.yml) · [MIT ライセンス](LICENSE)

Claude Code・Cursor・Codex に、設計・実装・レビュー・検証の進め方を教える個人用のツールキットです。一度入れると、どのリポジトリでも同じ頼み方で使えます。作業するリポジトリにはファイルを足しません。

- **短い依頼で仕上げまで進みます。** 「二重送信を直して」と頼むと、再現テスト、修正、自分の差分のレビュー、画面での確認、検査まで続けます。
- **「できました」を検査で確かめます。** ファイルを編集すると、エージェントが返答を終える前に軽い検査が自動で走り、失敗したらその場で直させます。コミットや PR の前には、`da-verify` が全部の検査を走らせます。
- **確かめていないことは「未確認」と書きます。**

## 入れる

Git、Bash、[Node.js 24 以上](.node-version)が必要です。macOS と Linux で確かめています。Windows は未確認です。

```bash
git clone https://github.com/bwkw/dotagents ~/private/dotagents
cd ~/private/dotagents
./scripts/setup.sh install --dry-run
./scripts/setup.sh install
```

続けて、組み合わせて使う上流のスキルを入れます。足りないものは `./scripts/setup.sh doctor` で分かります。

```bash
npx skills@1.7.4 add obra/superpowers -g -a claude-code -a cursor \
  -s writing-plans -s executing-plans -s receiving-code-review -s systematic-debugging \
  -s test-driven-development -s using-git-worktrees -s finishing-a-development-branch \
  -s verification-before-completion -s subagent-driven-development -s requesting-code-review
npx skills@1.7.4 add mattpocock/skills -g -a claude-code -a cursor -s grilling -s research
npx skills@1.7.4 add getsentry/skills -g -a claude-code -a cursor -s find-bugs
```

日本語の推敲に使う `yomiyasu` と、必要な時だけ足すスキルは[外部スキルの一覧](docs/external-skills.md)にあります。

- **Codex では、初回に `/hooks` で hook を信頼してください。** 信頼するまで検査は動きません。
- 更新した後は `install` をもう一度実行します。hook はコピーなので、`git pull` だけでは変わりません。
- テレメトリと組み込みスキルの設定を変えたくなければ `install --no-opinions`、外すなら `./scripts/setup.sh uninstall` です。
- `install` が何を自動で動かすかは [SECURITY.md](SECURITY.md) にあります。

## 頼む

普段の言葉で頼めば、合うスキルが選ばれます。名前で呼ぶ時は、Claude Code と Cursor では `/da-review`、Codex では `$da-review` のように打ちます。

| やりたいこと | スキル | 頼み方の例 |
|---|---|---|
| 動きや経緯、障害の原因を調べる | `da-investigate` | 「なぜこの条件で通知が飛ばないの？」 |
| 設計を固める、仕様や計画を書く | `da-plan` | 「承認の差し戻しを設計したい。壁打ちして」 |
| 作る、直す、テストを足す | `da-implement` | 「二重送信を直して、PR まで出して」 |
| 設計や PR の問題を見つける | `da-review` | 「この PR をレビューして」 |
| 出してよいか確かめる | `da-verify` | 「出してよいか確かめて」 |
| 設計の判断を残す | `da-adr` | 「この決定を ADR にして」 |
| PR の本文やレビュー依頼を書く | `da-pr` | 「PR の説明を書いて」 |

操作の説明動画は「この機能を CS に説明する動画を作って」と頼めます。

### `da-implement` が頼まれなくても進めること

1. 登録と編集、画面と CSV のように、対になる場所をそろえる
2. 自分の差分を `da-review` でレビューし、確かめた問題を直す
3. 変わった画面を実際に操作して撮影する
4. `da-verify` で検査する

PR の作成、画像の添付、CI の確認は、「PR まで出して」と頼んだ時だけ行います。1 から 4 が終わるまで PR は作りません。サインインが要る画面では、パスワードの入力を頼みます。マージはしません。[仕上げの詳しい手順](skills/da-implement/reference/finish.md)

## 自分のリポジトリの検査を登録する

1. 検査したいリポジトリで「`da-verify` の設定を作って」と頼みます。Git リモートと普段の検査コマンドを入れた設定の案が返ります。自分で書くなら[例](profiles/_example.node-pnpm.json)を写します。[書き方](skills/da-verify/reference/profile-authoring.md)
2. 案を **dotagents 側**の `~/private/dotagents/profiles/<名前>.json` に保存します。検査するリポジトリに置いても読まれません。
3. `./scripts/gate.sh profile <リポジトリのパス>` を実行します。保存したファイルのパスが出れば登録できています。

`profiles/` に足したファイルは Git の対象外なので、社内のコマンドを書いても公開されません。

登録した検査は `da-verify` が走らせます。`"auto": true` と書いた検査は、エージェントがファイルを編集した時に、返答を終える前にも自動で走ります。質問に答えただけの時は走りません。

`auto` は、変更したファイルだけの lint のように、数秒で終わる検査に付けます。テスト全体や、ファイルを書き換える検査には付けません。

| | 自動 | `da-verify` を頼んだ時 |
|---|---|---|
| 対象 | 編集したセッションと作業ツリー | リポジトリの全セッションと全 worktree |
| 検査が失敗した時 | 1 度だけ引き止めて直させる。まだ失敗するなら、失敗していると伝えて返答を終え、次の返答の終わりにまた検査する。同じ検査が 3 回続けて失敗したら、引き止めるのをやめる | 同じ |
| 走る検査 | `"auto": true` のものだけ | 全部。エージェントが実行できない検査は、結果を伝えるまで終わらない |
| 終わり方 | 走らせた検査が全部通ると、自動の検査は次に編集するまで止まる | `da-verify` が最後に解除する。解除を忘れても、12 時間 <!-- dotagents:owns 12 時間 --> 使わなければ外れる |

| 困った時 | すること |
|---|---|
| いま検査が有効か知りたい | `./scripts/gate.sh status <リポジトリのパス>` |
| 今回だけ止めたい | `./scripts/gate.sh disarm <リポジトリのパス>`。次に編集すると、また有効になる |
| 毎回は走らせたくない | その検査から `"auto": true` を消す。1 つも無ければ、自動では何も走らない |
| QA の手順書に沿って確かめてほしい | プロファイルの `qa_guide` に、手順書の `SKILL.md` の絶対パスを書く |
| 動いていない気がする | `./scripts/setup.sh status` で hook を、`./scripts/gate.sh profile <リポジトリのパス>` で登録を確かめる。どちらも正常なら `~/.claude/.dotagents-gate/trace.log` に理由がある |

`Bash` でファイルを書き換えた時は、見落とすことがあります。Cursor では返答の終わりを引き止められないので、代わりに、失敗を知らせるメッセージが次の依頼として送られます。出す前には `da-verify` を頼んでください。[ホストごとの違い](docs/harness-facts.md)

## 長い作業を人の手を離して回す

1 つのセッションで終わる作業は `da-implement` に頼みます。複数の作業を積んで、見ていない間に進めたい時は [takt](https://github.com/nrslib/takt/blob/main/docs/README.ja.md) が向いています。計画・実装・レビュー・修正の順番と停止条件を YAML で持ち、作業ごとに作業ツリーを分けます。

takt は既定で Claude のスキルを読みません。`da-*` を使うには [`provider_options.claude.skills.enabled` を `true` にします](https://github.com/nrslib/takt/blob/main/docs/configuration.md#claude-skill-inheritance-skills)。dotagents と組み合わせた動作は、まだ確かめていません。

## もっと知る

- [設計と仕組みの選び方](docs/design.md) · [決定の記録](docs/decisions.md)
- [変更する時の手順](CONTRIBUTING.md) · [スキルのひな型](_template/SKILL.md)
