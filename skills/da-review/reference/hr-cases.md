# 人事・労務のレビュー事例

変更に近い行から一つ選ぶ。操作順と確認したい結果はレビュー用の例で、リンク先はその問いのきっかけになった製品の公式資料。

| 変更が触れるもの | 試す操作順 | 確認する結果・問いの出典 |
|---|---|---|
| 所属と閲覧権限 | 兼務者の片方の所属を未来日で変更し、適用日の前後に旧上司が一覧を開く。所属を条件にした自動処理も動かす。 | 本人・雇用・所属のどの関係が変わったか。閲覧できる項目と自動処理の対象者を、それぞれの時点の規約から説明できるか。[Rippling のデータ権限](https://developer.rippling.com/documentation/rippling-platform/data-model/permissions)・[自動化の権限](https://developer.rippling.com/documentation/rippling-platform/developer/workflows/permissions) |
| 発令前の公開範囲 | 担当者が異動を代理申請し、発令前に従業員本人が履歴を開く。 | 申請画面、反映予定の従業員情報、履歴、監査ログの各入口で、発令前の情報を誰に見せる取り決めか。[SmartHR の代理申請と公開範囲](https://support.smarthr.jp/ja/info/update/6q6osbqhrr/) |
| 過去の異動と後続の発令 | 翌月の異動を登録した後、前月の異動日を訂正する。 | 入力日と適用日を区別できるか。後続の発令や承認結果のうち、どれを維持し、どれを再判定するか。[Workday の人事イベント訂正](https://doc.workday.com/workday-education/en-us/course-manuals/hcm-core-for-administrators/prepare-for-hire.html) |
| 締め済みの給与 | 給与を締めて支給した後、月初に遡って手当を変更し、元の明細と次回支給分を開く。 | 当時の支給額、再計算額、差額をどの記録から得るか。給与担当者は、差額がいつの変更によるものか追えるか。[COMPANY の遡及計算](https://www.works-hi.co.jp/products/payroll/payroll-bonus-calc) |
| 雇用契約の改定 | 昇給を申請し、署名や審査を待つ間に現地の給与締め日をまたぐ。 | 対象の契約で必要な同意は誰のものか。希望日、契約上の発効日、給与への反映回を区別できるか。[Deel の雇用代行契約の変更](https://help.letsdeel.com/hc/en-gb/articles/4409044036369-How-to-Request-Changes-to-an-Employer-of-Record-EOR-Contract) |
| 支払いの取消 | 引き落とし後に取消を依頼し、銀行側で資金を回収できなかった場合を追う。 | 取消受付と資金回収の結果を区別し、担当者が未回収額と次の処置を確認できるか。[Gusto の給与・支払いの訂正](https://support.gusto.com/article/106621949100000/change-cancel-or-reverse-a-payroll-or-payment-for-admins) |
