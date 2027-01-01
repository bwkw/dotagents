---
name: da-review
description: 設計や仕様に穴がないか、PR や手元の差分をレビューする時に使う。設計書や差分（`git diff`）を開く前に、このスキルだけを先に呼ぶ。業務のあるべき形を先に決め、設計・実装との差、不可逆な判断、層をまたぐ影響を調べ、決まりは証明や反例で確かめる。
argument-hint: "[設計書・change-id | PR URL・base・パス・all | 設計と差分]"
allowed-tools: Read, Grep, Glob, Write, Skill, Task, Artifact, WebFetch, Bash(git:*), Bash(gh:*), Bash(pnpm:*), Bash(npm:*), Bash(npx:*), Bash(yarn:*), Bash(make:*), Bash(bundle:*), Bash(node:*), Bash(lean:*), Bash(bash "${CLAUDE_SKILL_DIR}/reference/profile.sh"), Bash(bash "${CLAUDE_SKILL_DIR}/reference/measure-diff.sh" *)
metadata:
  source: bwkw/dotagents
---

# /da-review — あるべき形との差を返す

「この差分は正しいか」の前に「本来どうあるべきか」を問う。あるべき形を先に書き、設計や実装との差を所見にする。

**レビューは読み取り専用。** コード・設定・設計書を変更しない。成果物は、所見と、対象と持ち主に応じて作る概要・行コメントの下書きである。投稿は、下書きに対して明示の指示があった時だけ行う。

**最初にこのコマンドだけを実行し、次に、あるべき形を返答に書く。変更に関わる本文（実装、テスト、差分）はその後に開く。** <!-- dotagents:copy first-command -->

```bash
git status -sb; git log --oneline <比較元>..<比較先>; git diff --stat <比較元>...<比較先>
cat "${CLAUDE_SKILL_DIR}/reference/ideal-form.md" "${CLAUDE_SKILL_DIR}/reference/formal-methods.md"
```

PR なら 1 行目を `gh pr view <PR_URL> --json title,body,files,commits` に替える。設計を頼まれた時は `git log --oneline --all -10; grep -n '^#' <設計書>` に替え、目的・要件・決まりの節だけを読む。解決策（流れ、データの形、移行）の節は、あるべき形を書いた後に開く。設計と差分の両方なら、両方を実行する。

## 実行条件

| 条件 | 満たさない時 |
|---|---|
| 設計を頼まれた時は対象の仕様・計画が特定できる | プロファイルの `spec_system`（`${CLAUDE_SKILL_DIR}/reference/spec-system.md`）から解決し、それでも不明なら対象を尋ねる |
| 差分を頼まれた時は PR、ローカル差分、指定パスの範囲を確定できる | 引数なしのコードレビューは作業中の差分から始める。差分が空なら変更がないこと、取得に失敗したらその理由を伝える |
| 他人の PR と自分の作業を区別できる | 共有ブランチ等で曖昧な時は持ち主を尋ねる |

## 読むファイル

まず依頼・チケット・仕様を読み、対象に対応する手順だけを開く。差分なら、**実装と差分の本文は、あるべき形を書くまで開かない**。先に見てよいのは、変更ファイル名、行数、コミットメッセージ、PR の説明である。

`${CLAUDE_SKILL_DIR}` はこのスキルのディレクトリを指す。変数を展開しないホストでは、この SKILL.md の親ディレクトリから解決する。 <!-- dotagents:copy skill-dir -->

- **あるべき形**は設計でも差分でも最初に `${CLAUDE_SKILL_DIR}/reference/ideal-form.md` に従って書く。決まりは1つずつ `${CLAUDE_SKILL_DIR}/reference/formal-methods.md` の「使う条件」と照らし、当たるものは**必ず**その手段で確かめて「決まりの確かめ方」の表を残す。いつ確かめるかは、設計と差分それぞれの手順が決める。
- **設計**は `${CLAUDE_SKILL_DIR}/reference/design.md` の手順で進める。仕様の規約は `${CLAUDE_SKILL_DIR}/reference/spec-system.md` に従い、`spec_system` の validator は、禁止コマンドに該当しないことを確かめてから実行する。不可逆になる瞬間と移行順を示し、必ず **🧱 Landing plan** にリリース単位（別々に出せる変更）ごとの **What gates it**（出してよいと判断する確認方法）を含める。`${CLAUDE_SKILL_DIR}/reference/gaps-between-states.md` の「使う条件」に当たれば、状態と状態の「あいだ」（画面で見てから確定するまで、送ってから応答が返るまでなど）ごとの判断を確かめる。
- **差分・PR** は `${CLAUDE_SKILL_DIR}/reference/diff.md` の手順で進める。意図、対象 head、担当する層と差分の行数を確かめ、下の分担条件を適用する。
- **速さ・処理量・資源使用量の改善**をうたう変更は、`${CLAUDE_SKILL_DIR}/reference/performance.md` に従い、その主張を測って確かめる。
- **設計と差分の両方**を指定されたら両方の手順を使う。設計の約束・「あいだ」の判断・リリース単位の条件ごとに、実装側の該当箇所と確認結果を対応づける。所見の重複はまとめ、設計では想定できても現時点の実装で確かめられなかった点を明記する。

## 手順

設計と差分それぞれの手順は、上で開いたファイルに従う。差分レビューの分担だけは、ここで決める。

### 差分レビューの分担

既定は生成物を除く差分 **1,000 行以下** <!-- dotagents:owns 1,000 行 --> なら inline（同じ文脈で調べる）、超えたら fan-out（レビュー役に分担させる）とする。「所見を1件ずつ検証して」は検証の粒度を指定する依頼なので、既定の分担で各所見を調べる。別のエージェントでの検証を明示された時は、行数にかかわらず fan-out を選ぶ。

inline は各 `x-review-<layer>` を同じ文脈でスキルとして呼び（呼べないホストでは、その `SKILL.md` を開いて従い）、`inline, no subagents` と記録する。fan-out は親が担当ごとのレビュー役と所見ごとの `x-review-verifier` を起動する。モデルは継承する。起動できなければ inline で調べ、独立した検証は未実施だと記す。対象の一部だけを調べた場合はサンプルと明記し、未読の範囲を示す。

## 根拠の扱い

各所見に、対象の `path/file:L42`、影響、反証の結果を添える。実行して観測した結果、静的な裏付け、未判定を区別する。外部の主張には一次資料の URL を付ける。

## 完了条件

選んだ手順の完了条件を満たし、未確認の範囲を返す。「決まりの確かめ方」は小さい変更でも省かず、条件に当たる決まりが無ければ「対象なし」と理由を 1 行で書く。

変更概要は、同じ利用場面での変更前と変更後の違いから書き始める。どこまで追い、何を図・表・文で示すかは `${CLAUDE_SKILL_DIR}/reference/overview-artifact.md` の問いに照らして決める（自分の作業でページを作らない時は、このファイルを開かず、文だけで書く）。他人の PR では回答の冒頭に「誰の何がどう変わるか」と概要ページへのリンクを置く。投稿を頼まれたら対象の PR・head・行を照合し、指示された範囲だけ投稿する。PR の承認と変更の要求は、どちらにするかを利用者本人が指示した時だけ行う。

人に渡す日本語は、提示・保存・投稿の前に `yomiyasu` で推敲する（見出しの無い短い報告は、`yomiyasu` の「基本原則」に沿って読み直すだけでよい。未導入なら、主語・目的語・条件が抜けていないかを自分で読み直す）。見出しと順序、指定の書式、根拠の場所、引用、リンク、コマンド、終了コード、条件・数値・未確認事項は原文のまま保つ。 <!-- dotagents:copy yomiyasu -->
