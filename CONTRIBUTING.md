# 変更する時の手順

個人用のツールキットなので、fork して自分に合わせて使ってください。PR も歓迎します。

## 先に知っておくこと

**ここにあるのは、自動で実行されるコードと、エージェントが従う指示です。** `setup.sh install` は 4 つの hook を登録します。スキルはリンクなので、本文の変更は次に読まれた時から効きます。[何が動くか](SECURITY.md)

**壊れた時にどちらへ倒れるかを決めてください。** 変えた時は、選んだ向きと理由を PR に書きます。

| hook | 壊れた時 | 理由 |
|---|---|---|
| `dotagents-verify-gate.sh` | 止める | 黙って通る検査は、無いより悪い |
| `dotagents-auto-arm.sh`・`dotagents-lint-skill-frontmatter.sh`・`dotagents-japanese-writing.sh` | 通す | 普段の編集を邪魔しない |

## 手順

1. `AGENTS.md` の不変条件を読む。
2. 新しい挙動には、壊れたら落ちるテストを先に書く。
3. `./scripts/check.sh` を通し、出力を PR に貼る。CI だけで走るのは、秘密情報の検査、YAML とプロファイルの検査、動画の検査。
4. 決めたことを変えたら[決定の記録](docs/decisions.md)に足す。撤回した決定も、理由を付けて残す。
5. 絶対パスと自分の名前が入っていないことを確かめる。何も表示されなければ合格。

```bash
git grep -nE "/Users/|/home/[a-z]|$(id -un)" -- . ':!CONTRIBUTING.md'
```

コメントには、コードを見ても分からない制約と理由だけを書きます。経緯は決定の記録かコミットに書きます。

## 受け付けないもの

- 自分のリポジトリの `profiles/*.json`。実在のリポジトリ名や社内の規則が入るため、Git の対象外にしています。
- 上流のスキルの写し。上流で直されても、写しには届きません。
- 確かめていない挙動を事実として書くこと。[ホストの実挙動](docs/harness-facts.md)の「まだ確かめていないこと」に書いてください。

脆弱性は issue ではなく [Security Advisory](https://github.com/bwkw/dotagents/security/advisories/new) に報告してください。
