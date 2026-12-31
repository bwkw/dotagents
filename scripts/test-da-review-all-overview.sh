#!/usr/bin/env bash
# da-review が、ホストが持つ入れ物で単独の 1 枚の概要ページを出し続けることを確かめる。
# 各ホストで同じ手順を使い、変更に該当する問いと、その答えを裏付ける根拠を読者に渡す。

set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SKILL="$REPO/skills/da-review/SKILL.md"
DIFF="$REPO/skills/da-review/reference/diff.md"
REFERENCE="$REPO/skills/da-review/reference/overview-artifact.md"

require() {
  local file="$1" pattern="$2" explanation="$3"
  if ! grep -qF -- "$pattern" "$file"; then
    printf 'レビュー手順に欠落があります: %s\n' "$explanation" >&2
    exit 1
  fi
}

# スキルにその段階があり、参照ファイルを指している。
require "$SKILL" '${CLAUDE_SKILL_DIR}/reference/diff.md' "差分の経路"
for guide in "$DIFF" "$REPO/skills/da-review/reference/fan-out.md"; do
  require "$guide" '../SKILL.md#差分レビューの分担' "分担を決める入口への参照"
done
require "$SKILL" '## 差分レビューの分担' "分担の正本"
require "$DIFF" "## Step 5. 1 枚の概要ページ" "概要を出す専用の段階"
require "$DIFF" "overview-artifact.md" "概要の中身を定める参照ファイル"

# どの入れ物も名前が出ていて、黙って何も出さないホストが無い。
require "$REFERENCE" "Claude Code" "Claude Code の入れ物"
require "$REFERENCE" "Cursor" "Cursor の入れ物"
require "$REFERENCE" "どちらも無い場合" "どちらも無い時の代わり"

# ページは変更についてのもので、層の報告から外した正直さの行を載せる。
require "$REFERENCE" "何ができるようになったか" "変更で何ができるようになったか"
require "$REFERENCE" "既存との関係" "既存のものとの関係"
require "$REFERENCE" "決まっていないこと" "決まっていないことの洗い出しがページに載る"
require "$REFERENCE" "🔎" "読んだものと推測したものの区別"
require "$REFERENCE" "🔬" "除外したもの（選び方を後から検証できるように）"

printf '✓ da-review はこのホストの入れ物で 1 枚の概要ページを求める\n'

# fork に同じ PR 番号がある時も、下書きで確認したホスト・リポジトリ・head にだけ投稿する。
COMMENTS="$REPO/skills/_shared/review-comments.md"
require "$COMMENTS" '--hostname "$HOST"' "指定した PR のホスト"
require "$COMMENTS" 'repos/$REPO/pulls/$NUMBER/reviews' "指定した PR のリポジトリと番号"
require "$COMMENTS" '"commit_id"' "下書きを確認した head"
require "$COMMENTS" 'addPullRequestReview' "インラインだけをまとめて投稿する経路"
require "$COMMENTS" 'commitOID' "GraphQL でも下書きと同じ head を使う"
require "$COMMENTS" 'fullDatabaseId' "投稿したレビューの REST 用 ID で着地を確認する"

# 図の作成は同じ内部入口に届く。設計中の面談と画像生成はそれぞれ独立して利用できる。
for caller in skills/da-plan/SKILL.md skills/da-pr/reference/body.md skills/da-review/reference/overview-artifact.md skills/_shared/review-report.md; do
  require "$REPO/$caller" 'x-present' "$caller から設計図の生成に到達"
done
require "$REPO/skills/x-present/SKILL.md" 'reference/architecture.md' "設計・構成図専用の手順"
require "$REPO/skills/x-present/reference/architecture.md" 'PNG' "読者が開ける画像"

# 各問いが、確認先と、読み手に渡す図・表を同じ行に持つことを確かめる。
for view in 業務フロー図 状態遷移図 シーケンス図 アーキテクチャ図 データフロー図 判定表 時系列図 リリース依存図; do
  awk -F '|' -v view="$view" 'NF == 5 && $2 ~ /[^ ]/ && $3 ~ /[^ ]/ && index($4, view) {found=1} END {exit !found}' "$REFERENCE" || {
    echo "問い・確認先・表現の対応がありません: $view" >&2; exit 1;
  }
done
backend="$REPO/skills/x-review-backend"
for layer in backend frontend infra; do
  for guide in review-process.md perspectives.md; do
    require "$REPO/skills/x-review-$layer/SKILL.md" "\${CLAUDE_SKILL_DIR}/reference/$guide" "$layer の層から $guide への到達"
  done
done
require "$backend/reference/perspectives.md" '差分外の受信側' "一括処理で呼び出し先の取得・変換を確認する観点"

# 設計と差分の各入口から、同じ手順と事例集を読めること。
for skill in da-review x-review-backend x-review-frontend x-review-infra; do
  refs="$REPO/skills/$skill/reference"
  [[ "$refs/measure-diff.sh" -ef "$REPO/skills/_shared/measure-diff.sh" ]] || { echo "$skill の差分計測を呼べません" >&2; exit 1; }
  if [[ "$skill" == da-review ]]; then
    routes=(design-checklist.md)
  else
    routes=(review-process.md)
  fi
  for route in "${routes[@]}"; do
    require "$refs/$route" 'business-event.md' "$skill/$route の業務イベントの参照"
  done
  [[ "$refs/business-event.md" -ef "$REPO/skills/_shared/business-event.md" &&
     "$refs/hr-cases.md" -ef "$REPO/skills/da-review/reference/hr-cases.md" ]] || {
    printf '%s から業務イベントの手順または事例集を開けません\n' "$skill" >&2
    exit 1
  }
  require "$refs/business-event.md" 'hr-cases.md' "人事・労務の事例への経路"
done
printf '✓ 設計と差分の両方から業務イベントの手順と事例集を参照できます\n'

# 関連表は層に分ける前に 1 回だけ作り、すべての行に判定が付くまで閉じない。
# 定義の写しがあると片方だけ直され、作る側と閉じる側で見る方向がずれる。
SCOPE="$REPO/skills/_shared/related-scope.md"
for skill in da-review x-review-backend x-review-frontend x-review-infra; do
  [[ "$REPO/skills/$skill/reference/related-scope.md" -ef "$SCOPE" ]] || {
    echo "$skill から関連表の定義を開けません" >&2; exit 1;
  }
done
for guide in "$DIFF" "$REPO/skills/da-review/reference/"{fan-out,design-checklist}.md "$REPO"/skills/_shared/{review-process,business-event,review-report}.md; do
  require "$guide" 'related-scope.md' "$guide から関連表の定義に到達"
done
for direction in 同じ操作の別の入口 同じ決まりの別の場所 データの行き先 同じ扱いを受ける別の対象 すでにあるもの 決めたこと; do
  require "$SCOPE" "| **$direction** |" "関連を探す方向: $direction"
done
for verdict in 問題なし 所見 未確認 対象外; do
  require "$SCOPE" "| **$verdict** |" "関連表の判定: $verdict"
done
create_line="$(grep -n '^### 関連表を作る' "$DIFF" | cut -d: -f1 || true)"
layer_line="$(grep -n '^## Step 3. 層のレビュー' "$DIFF" | cut -d: -f1 || true)"
close_line="$(grep -n '^### 関連表を閉じる' "$DIFF" | cut -d: -f1 || true)"
[[ -n "$create_line" && -n "$layer_line" && -n "$close_line" ]] &&
  (( create_line < layer_line && layer_line < close_line )) || {
    echo "関連表を層の前に作り、層の後に閉じる順になっていません" >&2; exit 1;
  }
require "$REPO/skills/da-review/reference/fan-out.md" '業務の流れを見る役' "業務担当の役"
require "$REPO/skills/_shared/review-findings.md" '例外 3' "差分が原因で差分の外に出る問題を残す例外"
printf '✓ 関連表を層の前に作り、全行の判定で閉じます\n'

# あるべき形は関連表より先に、差分の実装から独立して書く。後に書くと、実装の説明になる。
IDEAL="$REPO/skills/_shared/ideal-form.md"
FORMAL="$REPO/skills/_shared/formal-methods.md"
for skill in da-review da-plan da-implement; do
  for shared in ideal-form.md formal-methods.md related-scope.md explore-states.mjs; do
    [[ "$REPO/skills/$skill/reference/$shared" -ef "$REPO/skills/_shared/$shared" ]] || {
      echo "$skill から $shared を開けません" >&2; exit 1;
    }
  done
  require "$REPO/skills/$skill/SKILL.md" 'reference/ideal-form.md' "$skill からあるべき形の手順に到達"
  require "$REPO/skills/$skill/SKILL.md" 'reference/formal-methods.md' "$skill から定理証明の手順に到達"
done
for guide in "$DIFF" "$REPO/skills/da-review/reference/design.md"; do
  require "$guide" 'ideal-form.md' "$guide からあるべき形の手順に到達"
  require "$guide" 'formal-methods.md' "$guide から定理証明の手順に到達"
done
ideal_line="$(grep -n '^### あるべき形を書く' "$DIFF" | cut -d: -f1 || true)"
[[ -n "$ideal_line" ]] && (( ideal_line < create_line )) || {
  echo "あるべき形を関連表より先に書く順になっていません" >&2; exit 1;
}
for question in 目的 変えられない事実 全体への影響 他社と標準; do
  require "$IDEAL" "| **$question** |" "あるべき形の問い: $question"
done
for requirement in 'sorry' '#print axioms' '実装の enum' '証明していない'; do
  require "$FORMAL" "$requirement" "定理証明の条件: $requirement"
done
# 実装や差分の本文を先に開くと、あるべき形が今の実装の説明になる。最初に打つ手で順番が決まる。
IMPL="$REPO/skills/da-implement/SKILL.md"
first_line="$(grep -n 'reference/ideal-form.md' "$IMPL" | head -1 | cut -d: -f1 || true)"
code_line="$(grep -n '既存テスト' "$IMPL" | head -1 | cut -d: -f1 || true)"
[[ -n "$first_line" && -n "$code_line" ]] && (( first_line < code_line )) || {
  echo "da-implement が、あるべき形より先に実装とテストを読ませています" >&2; exit 1;
}
# 本文を開くコマンドは、スキルの呼び出しと同じ返答で同時に出される。本文が届く前なので、description で先に伝える。
# 本文を読んだ後の最初のコマンドも丸ごと渡す。禁止の文だけでは守られなかった。
# 1 行に並んだコマンドを分けてから見る。行単位で見ると、隣の --stat に隠れて見逃す。
shows_body() {
  tr ';&|' '\n' | grep -E 'git (show|diff|log)|gh pr diff' | grep -v -- '--stat' \
    | grep -Eq 'git (show|diff)|gh pr diff|git log.* (-p|-u|--patch)( |$)'
}
for leak in 'git diff --stat a...b; git diff a...b' 'git log -p a..b' 'git status && git show HEAD' 'gh pr diff 1'; do
  shows_body <<<"$leak" || { echo "本文を出すコマンドを見逃します: ${leak}" >&2; exit 1; }
done
for skill in da-review da-implement; do
  sed -n '/^description:/p' "$REPO/skills/$skill/SKILL.md" | grep -Eq '(開く|する)前に、このスキルだけを先に呼ぶ' || {
    echo "${skill} の description が、本文を開く前に呼ぶことを伝えていません" >&2; exit 1; }
  first_block="$(awk '/^```bash/{on=1;next} /^```/{if(on)exit} on' "$REPO/skills/$skill/SKILL.md")"
  for part in 'git log' 'reference/ideal-form.md' 'reference/formal-methods.md'; do
    grep -Fq -- "$part" <<<"$first_block" || { echo "${skill} の最初のコマンドに ${part} がありません" >&2; exit 1; }
  done
  if shows_body <<<"$first_block"; then echo "${skill} の最初のコマンドが本文を出します" >&2; exit 1; fi
  awk '/^```bash/{exit 1} /^## /{exit 0}' "$REPO/skills/$skill/SKILL.md" && {
    echo "${skill} の最初のコマンドが、最初の節より後ろにあります" >&2; exit 1; }
done
# 設計のレビューでは設計書そのものが答えになる。最初に全文を開くと、書いてある解決策の説明になる。
REVIEW_HEAD="$(sed -n '1,/^## 実行条件/p' "$REPO/skills/da-review/SKILL.md")"
grep -Fq "grep -n '^#' <設計書>" <<<"$REVIEW_HEAD" || {
  echo "da-review の冒頭に、設計を頼まれた時の最初のコマンドがありません" >&2; exit 1; }
sed -n '/^description:/p' "$REPO/skills/da-review/SKILL.md" | grep -Fq '設計書や差分' || {
  echo "da-review の description が、設計書を開く前に呼ぶことを伝えていません" >&2; exit 1; }
# 見えない防御の想像だけで、反例のある不具合が質問に下がらないようにする。
require "$REPO/skills/_shared/review-evidence.md" '見えない場所で防がれているかもしれない' "想像上の防御で格下げしない"
require "$IDEAL" '返答に文で書き出す' "あるべき形を見える所に書かせる"
sed -n '/^## 完了条件/,$p' "$REPO/skills/da-review/SKILL.md" | grep -Fq '対象なし' || {
  echo "da-review の完了条件に、形式検証の対象が無い時の書き方がありません" >&2; exit 1; }
require "$REPO/skills/da-plan/reference/findings.md" 'reference/formal-methods.md' "修正計画も、直し方を形式検証で確かめる"
require "$REPO/skills/da-plan/reference/findings.md" '## 決まりの確かめ方' "修正計画に結果の表が残る"
# 省いても報告が完成して見えるので、完了条件で報告に書かせる。
done_section="$(sed -n '/^## 完了条件/,$p' "$IMPL")"
for item in '仕上げの記録' '対象なし'; do
  grep -Fq -- "$item" <<<"$done_section" || { echo "da-implement の完了条件に「${item}」がありません" >&2; exit 1; }
done
require "$REPO/skills/da-implement/reference/finish.md" '#### 仕上げの記録' "仕上げの 1 から 4 を報告に残す表"
# 条件の写しがあると片方だけ直され、狭い方を読んだ手順が形式検証を飛ばす。
for route in "$REPO"/skills/{da-review,da-plan,da-implement}/SKILL.md "$REPO"/skills/da-review/reference/{design,diff}.md; do
  require "$route" '「使う条件」' "$route が条件の定義を指す"
  require "$route" '決まりの確かめ方' "$route が結果の表を求める"
  require "$route" '必' "$route が必須と書く"
  if grep -Eq '状態の組み合わせ・日付' "$route"; then
    echo "$route に形式検証の条件の写しがあります。formal-methods.md だけに書きます" >&2; exit 1
  fi
done
require "$REPO/skills/da-review/reference/design-checklist.md" '決まりの確かめ方' "設計レビューの骨格に結果の表がある"
require "$REPO/skills/da-plan/reference/spec.md" '「決まりの確かめ方」の表を設計の節に残す' "仕様に結果の表が残る"
require "$REPO/skills/_shared/review-report.md" '決まりの確かめ方' "必須項目に結果の表がある"
# 許可が無いと、手順どおり「回避せず止まる」ので、証明も探索も実行されない。
for skill in da-review da-plan; do
  for tool in node lean; do
    require "$REPO/skills/$skill/SKILL.md" "Bash($tool:*)" "$skill が $tool を実行できる"
  done
done
for question in 値の比べ先 新しく通る対象; do
  require "$SCOPE" "**$question**" "関連表の問い: $question"
done
printf '✓ あるべき形を先に書き、定理証明と関連表へつなぎます\n'

# 担当外にも変更があるリポジトリで、ファイル名をそのまま渡して計測する。
fixture="$(mktemp -d)"
trap 'rm -rf "$fixture"' EXIT
cd "$fixture"
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
git init -q -b main
git -c user.name=test -c user.email=test@example.invalid commit -qm 初期化 --allow-empty
git checkout -qb change
printf '1\n2\n' > 'input [1].txt'
printf '1\n2\n3\n' > 'input 1.txt'
git add .
git -c user.name=test -c user.email=test@example.invalid commit -qm 変更

for route in "$REPO/skills/_shared/review-process.md"; do
  require "$route" '${CLAUDE_SKILL_DIR}/reference/measure-diff.sh' "$route から担当範囲の計測に到達"
done
measure="$REPO/skills/da-review/reference/measure-diff.sh"
scoped="$(bash "$measure" main HEAD 'input [1].txt')"
[[ "$scoped" == *"1 file changed, 2 insertions(+)"* ]] || { echo "担当外の変更を数えました: $scoped" >&2; exit 1; }
all="$(bash "$measure" '' HEAD)"
[[ "$all" == *"2 files changed, 5 insertions(+)"* ]] || { echo "全体の計測に失敗: $all" >&2; exit 1; }
empty="$(bash "$measure" HEAD HEAD)"
[[ "$empty" == *"0 files changed"* ]] || { echo "空の差分を識別できません: $empty" >&2; exit 1; }
if bash "$measure" unknown-base HEAD >/dev/null 2>&1; then
  echo "存在しない比較元を受け入れました" >&2
  exit 1
fi
git checkout -q main
printf '1\n' > 'base-only'
git add base-only
git -c user.name=test -c user.email=test@example.invalid commit -qm 比較元だけの変更
branch_diff="$(bash "$measure" main change)"
[[ "$branch_diff" == *"2 files changed, 5 insertions(+)"* ]] || { echo "分岐後に比較元だけで変更したファイルまで数えました: $branch_diff" >&2; exit 1; }
git checkout -q change
git branch -m main trunk
root_diff="$(bash "$measure" '' HEAD 'input [1].txt')"
[[ "$root_diff" == *"1 file changed, 2 insertions(+)"* ]] || { echo "既定ブランチのないローカル差分を測れません: $root_diff" >&2; exit 1; }
printf '✓ 各層から実際の Git 差分を計測し、担当範囲・空差分・比較元を区別できます\n'
