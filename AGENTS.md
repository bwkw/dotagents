# dotagents

個人用の AI 開発ツールキット。スキル・hook・リポジトリのプロファイルを、**Claude Code・Cursor・Codex の 3 つ**で同じように動く形でグローバルに 1 回入れる。Claude Code は `AGENTS.md` を読まないので、`CLAUDE.md` はここへのシンボリックリンク。

使い方とインストールは `README.md`、この形にした理由と仕組みの選び方は `docs/design.md`、決めたことと誤った判断は `docs/decisions.md`、hook の終了コードや時間切れの実挙動は `docs/harness-facts.md`。このファイルには、コードを見ても分からないことだけを書く。

**文書もスキル本文も日本語で書く。** 英語のまま残すのは、コード・識別子・コマンドと、スクリプトがパースする見出しだけ。文書やスキル本文を直したら `yomiyasu` スキルで推敲する。固有の用語は `.yomiyasu-words/allow.txt` で管理する。

## 不変条件

壊れてもエラーが出ず、動いているように見えるものだけを置く。「検査」は、破った時に何が落ちるか。

| | 守ること | 破ると | 検査 |
|---|---|---|---|
| 1 | スキルは `name` と `description` だけで動く。制約は本文に書く | Cursor と Codex は `allowed-tools`・`context`・`model` などを通知なく無視する | `verify-skills.sh` が `allowed-tools` と `context` だけ見る |
| 2 | 名前で呼ばれるスキル（`da-verify`・`x-review-*`・`x-present`）に `disable-model-invocation` を付けない | `Skill` での呼び出しも止まり、レビューの層を見ないまま「済み」と報告する | `verify-skills.sh`・lint hook |
| 3 | frontmatter の値に `": "` があれば引用符で囲む | 壊れた YAML でもメニューには出て、中身だけ読まれない | `verify-skills.sh`・lint hook |
| 4 | hook はコピーで入れ、リンクにしない。直したら `setup.sh install` を再実行する | リンクが切れると終了コード 127 になり、ホストは止めずに通す | `test-setup.sh` |
| 5 | スキル内の reference は `${CLAUDE_SKILL_DIR}` で指す | サブエージェントの作業場所からは相対パスが解決できない | `verify-skills.sh` |
| 6 | ゲートを掛けるのは `gate.sh arm` だけ。呼ぶのは `/da-verify` と、編集後の `dotagents-auto-arm.sh` の 2 つ | 証跡の表や、エージェントが実行できない検査の依頼が抜ける | `test-auto-arm.sh`・`test-verify-gate.sh` |
| 7 | 人が打つものは `da-*`、内部用は `x-*` | Cursor は内部用も一覧に出すので、名前でしか区別できない | `verify-skills.sh` |
| 8 | スキルに `metadata.source: bwkw/dotagents`、hook の出力に `[dotagents]` を付ける | 上流のスキルと区別できず、次の更新で消える場所を直してしまう | `verify-skills.sh` が `metadata.source` だけ見る |
| 9 | 秘密情報、所属先の名前、絶対パスを追跡ファイルに置かない。`setup.sh` は自分が書いた値だけを変える | 公開リポジトリなので漏れる。設定には他人の認証情報も入っている | 秘密情報は CI の gitleaks。名前と絶対パスは無いので、`CONTRIBUTING.md` のコマンドで確かめる |
| 10 | エージェントは `model: inherit` にする | セッションで選んだモデルを黙って上書きする。費用は起動する数で減らす | `verify-skills.sh` |

補足が要るもの:

- **2 と 7。** 呼び出し先の一覧は `verify-skills.sh` と lint hook の `dotagents:dmi-gate` / `dotagents:dmi-dispatch` の行にある。スキルの名前を変える時は、2 つの一覧と `` `x-review-<layer>` `` の形のプレースホルダも直す。
- **6。自動の緑は、全部の検査が通ったという意味ではない。** 自動は編集したセッションと作業ツリーにだけ掛かり、`"auto": true` の検査だけを走らせ、緑になれば外れる。残りは `/da-verify` が走らせる。手動はリポジトリの全 worktree に掛かり、`disarm` か 12 時間の放置で外れる。同じ検査が 3 回続けて失敗すると、どちらも `VERDICT` を残して止めるのをやめる。**解放されたゲートは緑ではない。**
- **6 の調べ方。** ゲートが動かなかったと思ったら `~/.claude/.dotagents-gate/trace.log` を読む。全呼び出しと通した理由がある。残す記録は隣の `verdicts.log`。
- **6 の複製。** `dotagents:gate-shared` ブロックは `scripts/gate.sh` と Stop hook でバイト単位で一致させる。hook は消えうるパスに依存できないので複製している。

## 進め方

**足す前に引く。** 使用記録がなく、どのスキルからも呼ばれないものは、消してから足す。スキルの description は全部が常に文脈に載り、1 つ足すたびに既存のスキルが選ばれにくくなる。

**同じ訂正を 2 回受けたら、文章ではなく仕組みで防ぐ。** 設計で起こせなくする、型か lint で止める、テストで見つける、文書に書く、の順に試す。文書は読み飛ばしても何も落ちないので最後にする。

**ユーザーの指示はスキルの記述より優先する。**

**テストから書く。** 先に失敗するテストを書き、それを通す。バグ修正は再現するテストから始める。実装の後に足したテストは、そう書いて報告する。協力者を全部スタブにせず、本物の境界を通す。純粋関数だけユニットテストにする。

**終わりは `./scripts/check.sh`。** hook とゲートを変えたら、検査が落ちるべき時に落ちることも確かめる。

## スキルを書く時

`_template/` から始める。節の順は、実行条件（成り立たない時にどう止まるか）、読むファイル（常に読む／この時だけ読む）、読み取り専用の宣言（調査とレビュー）、手順、根拠の扱い。

- `SKILL.md` は 12 KB 以下。自動圧縮の後は先頭の約 5,000 トークンしか戻らない。詳細は `reference/` に置く。
- 判断を変えない文は書かない。検査が強制していることを本文で繰り返さない。
- レビュー観点は、どの層にも効く仕組みを `skills/_shared/` に、そのスタックでの現れ方を各層の `reference/perspectives.md` に置く。両方に当たるなら `_shared/` に書き、層のファイルは 1 行で指す。

## 上流のスキルを入れる時

**必ず `-s` で名前を指定する。** 付けないとリポジトリ全体が入る。厳選した一覧は `README.md`。

`npx skills remove` は `~/.agents/skills/` の実体を残し、Cursor と Codex はそこを直接読む。外したら実体も消し、2 つの一覧が一致することを確かめる。

```bash
diff <(ls -1 ~/.agents/skills) <(ls -1 ~/.claude/skills)
```
