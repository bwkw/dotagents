# 対象 PR を特定し、本文を書く

## 依頼された差分を読む

URL があればそれを使う。現在のブランチなら `gh pr view --json url,title`、番号なら対象リポジトリを指定して `gh pr view <番号> --repo <所有者名/リポジトリ名> --json url,title` で URL を確定する。複数の候補が残る場合は対象を尋ねる。

```bash
gh pr view "$PR_URL" --json url,number,title,body,baseRefName,baseRefOid,headRefName,headRefOid,files,commits
gh pr diff "$PR_URL"
```

積み PR でも、その PR 自身の差分を使う。ローカルで再現する時は取得した base・head の SHA で `git diff BASE...HEAD` を使う。フォークを含め、ソースのリンクは変更が存在するリポジトリの head SHA に固定する。別リポジトリの issue や PR は完全な URL か `owner/repo#番号` で示す。

リポジトリの PR テンプレートから必須の記載事項を拾い、既存本文にある判断・確認結果・注意点と一緒に `pr-template.md` の該当する節へ入れる。見出しと順序は `pr-template.md` に従う。リポジトリの言語とチケット規約を引き継ぐ。言語が分からなければ、対象リポジトリのマージ済み PR を確かめる。

```bash
gh pr list --repo "$REPO" --state merged --limit 5 --json title,body
```

## 添付に使う素材を選ぶ

動作確認の画像は、記録した操作中に実画面を撮影したものを使う。比較する場合も、実画面を撮影した側だけを載せる。撮れていない側の結果は文章で示し、画像のために操作を再現したサンプルやモック画面を作らない。既存本文にある画像を動作確認に再掲する場合も、実画面での撮影を確認できるものを選ぶ。架空の検証データを使い、個人情報・認証情報・本番の値を写さない。代替テキストは画像で確認できる事実を書く。

構造や流れを図で説明する場合は、内部の `x-present` に読み手の問い・変更前の困りごと・同じ操作をした後の違い・base と head の経路の根拠を渡し、PNG と代替テキストを用意する。各矢印と分岐を該当版の実装と照合する。

画像はリポジトリにコミットせず、`gh` の添付で本文に載せる（gh 2.99.0 以上）。本文のファイルでは、画像を Markdown の画像記法で、本文のファイルからの相対パス（例: `./screen-after.png`）として参照する。同じファイルを `--attach` で渡すと、その参照が添付の URL に書き換わる。参照していないファイルは本文の末尾に足される。

```bash
gh pr edit "$PR_URL" --body-file "$TMPFILE" --attach ./screen-after.png --attach './flow.png#呼び出し順'
gh pr view "$PR_URL" --json title,body,headRefOid
```

private リポジトリの添付は、そのリポジトリを見られる人にだけ表示される。一部の添付が失敗しても本文は更新され、終了コードが 0 以外になるので、読み直して全部の参照が書き換わったことを確かめる。添付を使えない時（GitHub Enterprise Server、書き込み権限が無い）は、画像の場所を利用者に伝え、ブラウザで本文に貼ってもらう。ブラウザの cookie を読んで画像をアップロードする拡張と、URL を知る誰でも見られる secret gist は使わない。画像を用意できなければ、単独でも判断できる本文を返す。

## 下書きと反映

下書き依頼は対象 URL と文面を返して完了する。更新の明示指示がある時だけ、直前の head・本文・タイトルを読み直す。新しい編集を引き継ぎ、承認済みの文面に変更が必要なら新しい案を示す。

PR を作る時も、先に図と実画面の画像をそろえ、`pr-template.md` の照合を通してから `gh pr create --title "$TITLE" --body-file "$TMPFILE" --attach ./screen-after.png` を実行する。画像がそろわなければ、作る前に足りない画像と理由を利用者に伝える。

本文の更新ではリポジトリ外の一時ファイルを使う。画像を添える時は、上の `--attach` を同じコマンドに足す。

```bash
gh pr edit "$PR_URL" --body-file "$TMPFILE"
gh pr view "$PR_URL" --json url,title,body
```

タイトルだけなら `--title "$TITLE"`、両方なら両フラグを使う。再取得したタイトル・本文・head を直前の値と反映内容に照合する。画像は意図した節にあり、添付 URL に変わったことを確認する。反映した項目と URL を返す。
