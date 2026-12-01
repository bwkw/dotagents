# レビュアーに何を伝えるか

**最初の一文で、誰にとって何が変わるかを伝える。** 次に、その変更が必要だった条件を書く。軽微な PR は本文 2〜3 行で十分。見出しを埋めるために説明を繰り返さない。

## 本文の並び

広く使われている PR テンプレートとガイドは、要約（何を・なぜ）を先頭に置き、関連する課題、画面や図、確かめ方を続ける（出典は末尾）。この順に並べ、当てはまらない節は見出しごと書かない。

| 順 | 節 | 書く時 | 書くこと |
|---|---|---|---|
| 1 | 結論 | 常に | 誰にとって何が変わるか、なぜ必要か。チケット・issue のリンク |
| 2 | 画面・図 | 画面が変わる、構造や流れが変わる | 画面は変更前と変更後（新しい画面は変更後だけ）。構造は問いを 1 つに絞った図 1 枚。動きは動画 |
| 3 | 確認してほしいところ | 判断が要る箇所がある | 契約・分岐・移行順など一点と、その版の該当箇所 |
| 4 | 変更点 | 比べる変更が複数ある | 下の 3 列の表 |
| 5 | 動作確認 | 常に（検査だけでも書く） | 自動の検査はコマンドと結果。手で確かめたことは環境・データ・操作・観測と、そのスクリーンショット。未確認の範囲 |
| 6 | リリース・戻し方 | 手順や順序が要る | デプロイの順、移行、戻す時の注意 |

画像は本文に直接載せる。読み手は差分より先に画面と図で何が変わるかをつかみ、文章はその確認に使う。画像の作り方と貼り方は `body.md`。

## 小さい変更の例

CI の環境変数を設定する場所だけを移した変更なら、確認先を一つ添える。[この例の差分](https://github.com/bwkw/dotagents/commit/2936a7756d3925f868924eec0f3da9cd1a8c8aaf)

```markdown
動画の CI は、ランナーが決まった後で依存の保存先を設定するようにしました。
確認箇所は media ジョブです。依存を導入する直前のステップが `$RUNNER_TEMP` を使います。
```

## 画面が変わる時の例

設定画面に項目を足した PR なら、画面を本文の 2 番目に置き、手元で確かめた画面を動作確認に置く。下は添付した後の本文で、画像は `gh pr edit --attach` が書き換えた添付の URL を指す（書き方は `body.md`）。

```markdown
マッピングの編集で、複数ある記録から使う 1 件を選べるようにしました。2 件以上ある人だけがエラー行になります。

![選び方の欄。「1 件だけのときに使う」を選ぶと保存できる](https://github.com/user-attachments/assets/<添付-1>)

## 確認してほしいところ
選び方が要る列の決め方です（`mapping.ts` の該当関数）。多値の項目は数えません。

## 動作確認
- 単体テスト: `pnpm test`（801 件成功）
- 手元の画面（架空のデータ、日本語と英語、幅 400px と 880px）

| 日本語 | 英語・狭い幅 |
|---|---|
| ![日本語の画面](https://github.com/user-attachments/assets/<添付-2>) | ![英語の狭い幅の画面](https://github.com/user-attachments/assets/<添付-3>) |
```

## 構造が変わる時の例

作業ツリー間の失敗回数の混同を検出する PR なら、レビューの問いは「片方で失敗した直後、もう片方には何回と出るか」。次の例は、そのまま読者が期待値とテストを照合できる形にしている。

ゲートの有効化は両方の作業ツリーに引き継がれます。A だけで検査が 1 回失敗したとき、B の失敗回数は 0 のままです。

![A と B はゲートを共有し、失敗回数は A が 1、B が 0 になる](../../../docs/figures/worktree-isolation.png)

[実装に同じ操作を与えるテスト](../../../scripts/test-worktree-isolation.mjs)では、故意に失敗回数を共有した版で B にも 1 回と表示されることを確認します。

## 足すとレビューの判断が変わる情報

| 読み手の疑問 | 本文に残すもの |
|---|---|
| どこから読むと確認できるか | 契約・分岐・移行順など、差分の中で判断が必要な一点と、その版の該当箇所 |
| なぜ別の方法を採らなかったか | 実際に検討した案と、退けた制約や測定結果。関連する issue・設計・実測へのリンク |
| 何が確かめられたか | 入力や条件と観測結果。性能値には比較条件を添える。人や実環境に残る確認は `- [ ]` で操作と理由を書く |

利用者や運用者にとって比較すべき変更が複数あれば、以下の 3 列を使う。各セルは値か短い句とし、純粋な追加の変更前は `—`。リポジトリの言語に合わせて見出しを訳す。

<!-- dotagents:change-table | 領域 | 変更前 | 変更後 | -->
| 領域 | 変更前 | 変更後 |
|---|---|---|
| CSV の日付 | 現地時刻 | UTC |
| API の日付 | — | UTC |

本人が書いた注意点や未確認事項は更新後も残す。一文を削っても読み手の確認先・判断が変わらなければ、その文は省く。

## 並びの出典

- 要約を 1 行目に置き、なぜ・短所・背景を本文に書く: [Google Engineering Practices](https://google.github.io/eng-practices/review/developer/cl-descriptions.html)
- 問題・やり方・結果と、重点的に見てほしい箇所を書く: [GitHub Docs](https://docs.github.com/en/pull-requests/collaborating-with-pull-requests/getting-started/helping-others-review-your-changes)
- UI の変更は変更前・変更後の画面を必須にし、手元での確かめ方を書く: [GitLab の MR テンプレート](https://gitlab.com/gitlab-org/gitlab/-/raw/master/.gitlab/merge_request_templates/Default.md)・[GitLab の開発ガイド](https://docs.gitlab.com/development/contributing/merge_request_workflow/)
- テストの節にコマンドと結果、UI ならスクリーンショットや動画を求める: [React の PR テンプレート](https://raw.githubusercontent.com/facebook/react/main/.github/PULL_REQUEST_TEMPLATE.md)
- 利用者への影響と関連 issue を節にする: [Kubernetes の PR テンプレート](https://raw.githubusercontent.com/kubernetes/kubernetes/master/.github/PULL_REQUEST_TEMPLATE.md)
