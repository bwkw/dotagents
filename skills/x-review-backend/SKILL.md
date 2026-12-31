---
name: x-review-backend
description: da-review のバックエンド層レビュー。サーバー側のソース、Prisma スキーマとマイグレーション、契約と DTO、キュー、ジョブ、依存関係を見る。da-review が変更を分類して呼び出した時に動く。レビューは直接これではなく da-review から行う。読み取り専用。
allowed-tools: Bash(bash "${CLAUDE_SKILL_DIR}/reference/measure-diff.sh" *)
metadata:
  source: bwkw/dotagents
---

# /x-review-backend — バックエンド層レビュー

最優先は不可逆性（出したら戻せないもの、データを壊すもの、制御できない利用側の後方互換を壊すもの）。

**読み取り専用。コードも設定も変更しない。**

## 実行条件

担当する範囲にこの層のファイルが 1 つも無ければ、変更なしと報告して止まる。差分を取得できない時の扱いは、下の手順の Step 1 にある。 <!-- dotagents:copy layer-precondition -->

## 手順

`${CLAUDE_SKILL_DIR}/reference/review-process.md` の Step 1〜7 と完了条件に従い、層の観点は `${CLAUDE_SKILL_DIR}/reference/perspectives.md` から取る。どちらかを開けなければ、レビューせずにそう報告する。 <!-- dotagents:copy layer-entry -->

`${CLAUDE_SKILL_DIR}` はこのスキルのディレクトリを指す。変数を展開しないホストでは、この SKILL.md の親ディレクトリから解決する。 <!-- dotagents:copy skill-dir -->

## この層で特に注意すること

- 設計はそもそも正しいか、依存している既存の実装に問題はないか、既にある危険なパターンをもう 1 つ増やしていないかを、差分の外まで見て確かめる。
- 「そもそもこう作るべきでない」はファイル単位の精査では見つからない。観点クラスタ 0（設計の妥当性と前提への疑い）は、1 行の差分でも行う。
