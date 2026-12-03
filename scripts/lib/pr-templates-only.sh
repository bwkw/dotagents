#!/usr/bin/env bash
# 終了 0 は、比較した差分が PR テンプレートだけだった場合に限る。
set -u
base=${1:-}
[[ "$base" =~ ^[0-9a-f]{40}$ && ! "$base" =~ ^0+$ ]] || exit 1

# depth=2 で通常の push と PR のマージ結果を比較できる。複数コミットの push では比較元だけを取得する。
if ! git cat-file -e "${base}^{commit}" 2>/dev/null; then
  git fetch --quiet --no-tags --depth=1 origin "$base" || exit 1
fi
files=$(git diff --name-only --no-renames --ignore-submodules=none "$base" HEAD --) || exit 1
[[ -n "$files" ]] || exit 1
while IFS= read -r path; do
  case "$path" in
    .github/PULL_REQUEST_TEMPLATE.md|skills/da-pr/reference/pr-template.md) ;;
    *) exit 1 ;;
  esac
done <<< "$files"
