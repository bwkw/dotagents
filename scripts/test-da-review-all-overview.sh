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
require "$DIFF" "## Step 5. 1 枚の概要ページ" "概要を出す専用の段階"
require "$DIFF" "overview-artifact.md" "概要の中身を定める参照ファイル"
require "$DIFF" "Claude Code では Artifact、Cursor では Canvas" "ホストごとの入れ物"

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
COMMENTS="$REPO/skills/_shared/pr-comments.md"
require "$COMMENTS" '--hostname "$HOST"' "指定した PR のホスト"
require "$COMMENTS" 'repos/$REPO/pulls/$NUMBER/reviews' "指定した PR のリポジトリと番号"
require "$COMMENTS" '"commit_id"' "下書きを確認した head"
require "$COMMENTS" 'addPullRequestReview' "インラインだけをまとめて投稿する経路"
require "$COMMENTS" 'commitOID' "GraphQL でも下書きと同じ head を使う"
require "$COMMENTS" 'fullDatabaseId' "投稿したレビューの REST 用 ID で着地を確認する"

# 図の作成は同じ内部入口に届く。設計中の面談と画像生成はそれぞれ独立して利用できる。
for caller in skills/da-plan/SKILL.md skills/da-pr/reference/body.md skills/da-review/reference/overview-artifact.md skills/_shared/report-format.md; do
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
for route in review-process-brief.md review-process.md; do
  grep -F "$route" "$backend/SKILL.md" | grep -F 'perspectives.md' > /dev/null || {
    echo "$route から BE のレビュー観点に到達できません" >&2; exit 1;
  }
done
require "$backend/reference/perspectives.md" '差分外の受信側' "一括処理で呼び出し先の取得・変換を確認する観点"

# 単層の簡略版は通常版を開かない。設計を含む各入口から同じ手順と事例集を読めること。
for skill in da-review x-review-backend x-review-frontend x-review-infra; do
  refs="$REPO/skills/$skill/reference"
  if [[ "$skill" == da-review ]]; then
    routes=(design-checklist.md)
  else
    routes=(review-process.md review-process-brief.md)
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
printf '✓ 設計・通常版・簡略版から業務イベントの手順と事例集を参照できます\n'
