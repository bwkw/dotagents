---
name: x-review-infra
description: da-review のインフラ層レビュー。Terraform、CDK、CloudFormation、SAM、Kubernetes、IAM、ネットワーク、パイプライン、CI の権限を見る。da-review が変更を分類して呼び出した時に動く。レビューは直接これではなく da-review から行う。読み取り専用。
allowed-tools: Bash(bash "${CLAUDE_SKILL_DIR}/reference/measure-diff.sh" *)
metadata:
  source: bwkw/dotagents
---

# /x-review-infra — インフラ / IaC 層のレビュー

最優先は不可逆性（リソースの置き換え、state の喪失、権限の拡大）。

**読み取り専用。コードも設定も変更しない。plan / apply / deploy も実行しない。**

## 実行条件

担当する範囲にこの層のファイルが 1 つも無ければ、変更なしと報告して止まる。差分を取得できない時の扱いは、下の手順の Step 1 にある。 <!-- dotagents:copy layer-precondition -->

## 手順

`${CLAUDE_SKILL_DIR}/reference/review-process.md` の Step 1〜7 と完了条件に従い、層の観点は `${CLAUDE_SKILL_DIR}/reference/perspectives.md` から取る。どちらかを開けなければ、レビューせずにそう報告する。 <!-- dotagents:copy layer-entry -->

`${CLAUDE_SKILL_DIR}` はこのスキルのディレクトリを指す。変数を展開しないホストでは、この SKILL.md の親ディレクトリから解決する。 <!-- dotagents:copy skill-dir -->

## この層で特に注意すること

- 「Terraform ではリソースの置き換えは起きない」という主張は、実環境の plan を見るまで仮説として扱う。見ていなければ「未確認」と書いて 👤 にし、どのコマンドを実行すれば確定するかを示す。
- そもそもこの種類と構成のリソースで正しいか、このアカウントや VPC に置くべきかを問う。IAM で付与した権限の及ぶ範囲が、書いた人の意図にとどまらず、条件やスコープ指定で実際に制限されているかも問う。属性 1 つの変更が置き換えを強いることがある。
- **破壊的変更と権限拡大は、起きる条件を証明できなくても重大度を下げない。** 「ポリシーが許す」と「何かがその経路を使う」は別の主張だが、誤った時に回復できないためである。
- `silent-failure-patterns.md` のうち、パターン 4（実行時に読む設定とデプロイ順序）はこの層で最もよく出る。パラメータストアの値やシードで投入したカタログは、アプリのロールアウト時ではなく、書き込んだ瞬間に反映される。

## この層だけの完了条件

- [ ] 論理 ID や物理名など、同じリソースかどうかを決める属性が変わったリソースをすべて挙げた
- [ ] 置き換えや state 喪失の可能性をすべて、確認するコマンドを付けて ⛔ に並べた
- [ ] 破壊的変更や権限拡大の所見を、起きにくいという理由だけで格下げしていない
- [ ] plan の出力を見ていないなら、🔎 にそう書いた

## ガードレール

- `terraform plan/apply`、`cdk diff/deploy`、その他のデプロイコマンドを実行しない。plan でも認証情報が要り、state を書くことがある。ユーザーに実行してもらうコマンドを示す。
