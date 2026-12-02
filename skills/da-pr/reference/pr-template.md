# PR 本文のテンプレート

`da-pr` で下書き・更新する本文の見出し、順序、表はこのファイルに従う。リポジトリで求められる記載事項は該当する節に入れる。利用者がこの依頼で別の書式を指定した場合はその書式を使う。

## 骨組み

次の見出しを表記どおり、この順で使う。本文は `## 結論` から始める。`## 結論`、`## 結果`、`## 動作確認` は必須。任意の節は条件を満たすものだけを使う。

```markdown
## 結論

（誰にとって何が変わるか。必要になった理由と関連チケットのリンク。）

## 結果

（変更後に何がどうなるかを簡潔に書き、結果が伝わる図を必ず 1 点載せる。）

## 確認してほしいところ

（判断が要る箇所と、対象の head に固定した参照先がある場合。）

## 変更点

（読み手が比較する変更が複数ある場合。）

## 動作確認

（操作、観測した結果、実行したテストと結果。操作中に撮影した画像がある場合はここに置く。確認できていない範囲も書く。）

## リリース・戻し方

（反映順、移行、戻し方に注意がある場合。）
```

本文には括弧書きの指示を残さない。

## 結果に置く図

変更後の構造、流れ、状態のうち、読み手に伝えたいことを 1 つ選んで図にする。画像を添付できない場合は、本文に Mermaid の図を入れる。

- 変更後の説明に続けて、`## 結果` の最後に置く
- 図の直前に「図: 」で始まる一文を置き、何の構造・流れを表す図かを書く（例: `図: 取り込みが Confidential の置き場に書き、一覧と中身の API が読む流れ`）
- 画像の代替テキストには図で読み取れる事実を書く
- 操作中に撮ったスクリーンショットは `## 動作確認` の対応する結果の直後に置く

## 変更点の表

各セルは短い句で書く。純粋な追加の変更前は `—` と書く。

<!-- dotagents:change-table | 領域 | 変更前 | 変更後 | -->
| 領域 | 変更前 | 変更後 |
|---|---|---|
| CSV の日付 | 現地時刻 | UTC |
| API の日付 | — | UTC |

## 本文の照合

1. 本文の一行目が `## 結論` で、その下に変更の要点があること、見出しの表記と順序が骨組みと一致すること、任意の節と記載事項が対応することを確認する。`## 結果` に変更後の説明と図が 1 点あることを確認する。
2. 動作確認は実際に行った操作と結果を書く。操作中に撮影したスクリーンショットは、対応する結果の直後に一度だけ掲載する。変更前後の両方を実際に撮った場合は、同じ節で並べてよい。画像がない操作は文章で記録する。サンプル画像、モック画面、画像の仮置きは本文に入れない。
3. 既存本文の判断・確認結果・未確認事項・関連リンクを照合する。画像は何をどの環境で撮ったか、あとから区別できることを確認する。添付後は `body.md` の手順で反映結果を読み直す。

## 並びの出典

- 要約を 1 行目に置き、なぜ・短所・背景を本文に書く: [Google Engineering Practices](https://google.github.io/eng-practices/review/developer/cl-descriptions.html)
- 問題・やり方・結果と、重点的に見てほしい箇所を書く: [GitHub Docs](https://docs.github.com/en/pull-requests/collaborating-with-pull-requests/getting-started/helping-others-review-your-changes)
- UI の変更は変更前・変更後の画面を必須にし、手元での確かめ方を書く: [GitLab の MR テンプレート](https://gitlab.com/gitlab-org/gitlab/-/raw/master/.gitlab/merge_request_templates/Default.md)・[GitLab の開発ガイド](https://docs.gitlab.com/development/contributing/merge_request_workflow/)
- テストの節にコマンドと結果、UI ならスクリーンショットや動画を求める: [React の PR テンプレート](https://raw.githubusercontent.com/facebook/react/main/.github/PULL_REQUEST_TEMPLATE.md)
- 利用者への影響と関連 issue を節にする: [Kubernetes の PR テンプレート](https://raw.githubusercontent.com/kubernetes/kubernetes/master/.github/PULL_REQUEST_TEMPLATE.md)
