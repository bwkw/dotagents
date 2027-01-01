---
name: x-domain-employment-procedures
description: 入社・退職・社会保険の手続きの業務知識。雇用契約、就労資格の確認、労働条件の明示、入退社の届出、資格の取得と喪失、離職の書類、海外派遣、届出の訂正と取消、書類の保存に関わる機能を設計・実装・レビューする時に、コードを読む前に使う。期限・起点の日・宛先を国ごとに、出典つきで確かめる。
metadata:
  source: bwkw/dotagents
---

# /x-domain-employment-procedures — 入社・退職・社会保険の手続きの業務知識

1 つの入社や退職から、宛先と期限の違う届出がいくつも出る。どの届出が要り、いつまでに誰へ出すかを、国ごとに確かめる。

## 実行条件

入社・在籍中の変更・退職・社会保険の届出のどれかに触れる変更で使う。

## 読むファイル

`${CLAUDE_SKILL_DIR}` はこのスキルのディレクトリを指す。変数を展開しないホストでは、この SKILL.md の親ディレクトリから解決する。 <!-- dotagents:copy skill-dir -->

| 順 | 知りたいこと | 正とする場所 |
|---|---|---|
| 1 | 進め方と報告の形 | `${CLAUDE_SKILL_DIR}/reference/domain-knowledge.md` |
| 2 | どの国でも決めること（問いと持ち方） | `${CLAUDE_SKILL_DIR}/reference/design-axes.md` |
| 3 | ある国の決まり | `${CLAUDE_SKILL_DIR}/reference/countries/<国コード>.md` |
| 4 | 製品で決めていること、製品が持つ様式と届出の仕組み | ツールキットのルートの `profiles/employment-procedures.md` |
| 5 | 日付・判定の例と操作順 | `${CLAUDE_SKILL_DIR}/reference/cases.md` |

## この領域で加えること

- 期限や加入の判定の変更では、境目の前日・当日・翌日をテストにする。
- 届出が絡む変更では、届出ごとに「起点の日・期限・宛先」を 1 行ずつ添える。
- 労働時間・賃金・保険料と税の計算は `x-domain-labor-payroll` に書く。
