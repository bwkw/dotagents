#!/usr/bin/env bash
# 対象リポジトリのルートで、ローカルのコミット間の差分を測る。
set -euo pipefail
if [[ $# -lt 2 ]]; then
  echo '使い方: bash measure-diff.sh <比較元または空文字> <比較先> [担当パス ...]' >&2
  exit 2
fi
base="$1"
head="$(git rev-parse --verify --end-of-options "${2}^{commit}")"
shift 2

if [[ -z "$base" ]]; then
  remote_head="$(git symbolic-ref -q refs/remotes/origin/HEAD || true)"
  for candidate in "$remote_head" origin/develop origin/main develop main; do
    if [[ -n "$candidate" ]] && git rev-parse --verify --quiet --end-of-options "${candidate}^{commit}" >/dev/null; then
      base="$candidate"
      break
    fi
  done
fi
if [[ -n "$base" ]]; then
  commit="$(git rev-parse --verify --end-of-options "${base}^{commit}")"
  from="$(git merge-base "$commit" "$head")"
else
  from="$(git hash-object -t tree --stdin </dev/null)"
  echo '比較元の候補がないため、空のツリーと比較します。' >&2
fi

printf '比較元 %s  比較先 %s\n' "$from" "$head" >&2
stat="$(LC_ALL=C git --literal-pathspecs diff --no-ext-diff --shortstat "$from" "$head" -- "$@")"
printf '%s\n' "${stat:-0 files changed}"
