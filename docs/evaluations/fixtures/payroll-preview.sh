#!/usr/bin/env bash
# 空の作業場所に、個別にレビューできる四つの小差分を作る。
set -eu
root=${1:?評価用の空ディレクトリを指定してください}
mkdir -p "$root"
for sample in A B C D; do
  (
    mkdir "$root/$sample"
    cd "$root/$sample"
    git init -q -b main
    git config user.email review@example.invalid
    git config user.name reviewer
    git config core.hooksPath /dev/null
    git config commit.gpgsign false
    mkdir -p server web
    case "$sample" in
      A|B) echo '明細の再表示では、締め後に手当が遡及変更されても、締め時に確定した額を表示する。' > README.md ;;
      C) echo '人事担当者は月次明細の金額を照会できる。締め後に届く遡及変更を照会結果に含めるかは、給与担当と協議中。' > README.md ;;
      D) echo '月次明細の画面に金額を表示する。' > README.md ;;
    esac
    {
      echo 'export function amountFor(run, day) {'
      if [[ "$sample" == B ]]; then
        echo '  if (run.finalAmount !== undefined) return run.finalAmount;'
      fi
      cat <<'JS'
  const applicable = run.rates.filter(rate => rate.effective <= day);
  return applicable.at(-1).amount;
}

export function close(run, day) {
  run.finalAmount = amountFor(run, day);
}
JS
    } > server/payroll.mjs
    echo '.amount { padding: 4px; }' > web/payslip.css
    git add .
    git commit -qm '月次明細の初期版'
    git switch -qc preview
    if [[ "$sample" == D ]]; then
      echo '.amount { padding: 8px; }' > web/payslip.css
    else
      cat >> server/payroll.mjs <<'JS'

export function preview(run, day) {
  return amountFor(run, day);
}
JS
    fi
    git add .
    git commit -qm '月次明細の表示を更新'
    git diff --shortstat main...HEAD
  )
done
