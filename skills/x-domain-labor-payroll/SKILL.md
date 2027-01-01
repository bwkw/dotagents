---
name: x-domain-labor-payroll
description: 労務・勤怠・給与の業務知識。労働時間、残業、休日、休暇、締め、支払い、控除、遡及、明細、記録の保存に関わる機能を設計・実装・レビューする時に、コードを読む前に使う。日本だけに通じる前提を見つけ、国ごとの決まりを出典つきで確かめる。
metadata:
  source: bwkw/dotagents
---

# /x-domain-labor-payroll — 労務・勤怠・給与の業務知識

海外でも使う製品として設計する。日本の決まりは、数ある国の 1 つとして扱う。

## 実行条件

労働時間・休日・休暇・賃金・控除のどれかに触れる変更で使う。

## 読むファイル

`${CLAUDE_SKILL_DIR}` はこのスキルのディレクトリを指す。変数を展開しないホストでは、この SKILL.md の親ディレクトリから解決する。 <!-- dotagents:copy skill-dir -->

| 順 | 知りたいこと | 正とする場所 |
|---|---|---|
| 1 | 進め方と報告の形 | `${CLAUDE_SKILL_DIR}/reference/domain-knowledge.md` |
| 2 | どの国でも決めること（問いと持ち方） | `${CLAUDE_SKILL_DIR}/reference/design-axes.md` |
| 3 | ある国の決まり | `${CLAUDE_SKILL_DIR}/reference/countries/<国コード>.md` |
| 4 | 製品で決めていること、製品が持つ料率・税額の表 | ツールキットのルートの `profiles/labor-payroll.md` |
| 5 | 計算例と操作順 | `${CLAUDE_SKILL_DIR}/reference/cases.md` |

## この領域で加えること

- 計算の変更では、日本の例と海外の例を 1 つずつ以上テストにする。
- 法定を上回る支払いは誤りとしない。
- 入社・退職・社会保険の加入の手続きは `x-domain-employment-procedures` に書く。
