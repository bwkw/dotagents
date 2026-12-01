# 対象 PR を固定して説明を作る

## 依頼された差分を読む

URL があればそれを使う。現在のブランチなら `gh pr view --json url,title`、番号なら対象リポジトリを指定して `gh pr view <番号> --repo <所有者名/リポジトリ名> --json url,title` で URL を確定する。複数の候補が残る場合は対象を尋ねる。

```bash
gh pr view "$PR_URL" --json url,number,title,body,baseRefName,baseRefOid,headRefName,headRefOid,files,commits
gh pr diff "$PR_URL"
```

積み PR もその PR の差分を使う。ローカルで再現する時は取得した base・head の SHA で `git diff BASE...HEAD` を使う。フォークを含め、ソースのリンクは変更が存在するリポジトリの head SHA に固定する。別リポジトリの issue や PR は完全な URL か `owner/repo#番号` で示す。

リポジトリの PR テンプレ・言語・チケット規約と、既存本文にある担当者の判断や手動確認を引き継ぐ。言語が分からなければ、対象リポジトリのマージ済み PR を確かめる。なお判断できない時は聞く。

```bash
gh pr list --repo "$REPO" --state merged --limit 5 --json title,body
```

## 読み手が判断できる長さにする

`${CLAUDE_SKILL_DIR}/reference/pr-template.md` の短い例と構造が変わる例から、今回の変更に合う形を選ぶ。タイトルはリポジトリの一覧で意味が通る動詞を使う。本文の先頭で結論を伝え、確認が必要な条件だけを続ける。

## 画面と図を載せる

画面が変わる PR は、変更前と変更後の画面を載せる。構造や流れが変わる PR は、読み手が確かめたい問いを一つに絞った図を一枚載せる。「どこで保存してから応答するか」なら呼び出し順、「誰が再試行するか」なら担当と失敗経路を示す。変わった経路を区別し、各矢印・分岐を該当版の実装と照合する。

図は内部の `x-present` に問い・対象 head・経路の根拠を渡し、PNG と代替テキストを用意する。画面は実物か、本物の部品にモックの値を渡したプレビューを撮る。値は架空のデータにし、個人情報・認証情報・本番の値を写さない。手元や検証環境で画面を確かめた時は、その画面を「動作確認」の節に置き、環境・データ・操作を添える。代替テキストには、画像を見られない人にも伝わる結論を書く。

画像はリポジトリにコミットせず、`gh` の添付で本文に載せる（gh 2.99.0 以上）。本文のファイルでは、画像を Markdown の画像記法で、本文のファイルからの相対パス（例: `./screen-after.png`）として参照する。同じファイルを `--attach` で渡すと、その参照が添付の URL に書き換わる。参照していないファイルは本文の末尾に足される。

```bash
gh pr edit "$PR_URL" --body-file "$TMPFILE" --attach ./screen-after.png --attach './flow.png#呼び出し順'
gh pr view "$PR_URL" --json body --jq .body | grep -c 'github.com/user-attachments/assets/'
```

private リポジトリの添付は、そのリポジトリを見られる人にだけ表示される。一部の添付が失敗しても本文は更新され、終了コードが 0 以外になるので、読み直して全部の参照が書き換わったことを確かめる。添付を使えない時（GitHub Enterprise Server、書き込み権限が無い）は、画像の場所を利用者に伝え、ブラウザで本文に貼ってもらう。ブラウザの cookie を読んで上げる拡張と、URL を知る誰でも見られる secret gist は使わない。画像を用意できなければ、単独でも判断できる本文を返す。

## 下書きと反映

下書き依頼は対象 URL と文面を返して完了する。更新の明示指示がある時だけ、直前の head・本文・タイトルを読み直す。新しい編集を引き継ぎ、承認済みの文面に変更が必要なら新しい案を示す。

本文の更新ではリポジトリ外の一時ファイルを使う。画像を添える時は、上の `--attach` を同じコマンドに足す。

```bash
gh pr edit "$PR_URL" --body-file "$TMPFILE"
gh pr view "$PR_URL" --json url,title,body
```

タイトルだけなら `--title "$TITLE"`、両方なら両フラグを使う。再取得した値を突き合わせ、反映した項目と URL を返す。
