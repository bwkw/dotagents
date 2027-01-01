#!/usr/bin/env bash
# このリポジトリの検査を 1 コマンドで全部回す。
#
#   scripts/check.sh          全部を実行
#   scripts/check.sh --fast   動作のテストを省く（構文と lint などの短い検査だけ）

set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO"

FAST=0
[[ "${1:-}" == "--fast" ]] && FAST=1

# 端末でない時は、ログに ANSI を残さない。
if [[ -n "${NO_COLOR:-}" || ! -t 1 ]]; then
  c_green=''; c_red=''; c_dim=''; c_off=''
else
  c_green=$'\033[32m'; c_red=$'\033[31m'; c_dim=$'\033[2m'; c_off=$'\033[0m'
fi
failed=()

# 予測できる名前はシンボリックリンク攻撃の標的になる。`-t` は BSD と GNU で意味が違うので、完全な型で書く。
LOG="$(mktemp "${TMPDIR:-/tmp}/dotagents-check.XXXXXX")" || { echo "mktemp に失敗した" >&2; exit 1; }
trap 'rm -f "$LOG"' EXIT INT TERM

step() { # step <label> <command...>
  local label="$1"; shift
  printf '%s── %s%s\n' "$c_dim" "$label" "$c_off"
  if "$@" >"$LOG" 2>&1; then
    printf '%s✓%s %s\n' "$c_green" "$c_off" "$label"
  else
    printf '%s✗%s %s\n' "$c_red" "$c_off" "$label"
    # 最初のエラーが原因で、残りはその帰結のことが多いので、先頭も出す。
    if [[ "$(wc -l < "$LOG")" -gt 40 ]]; then
      head -20 "$LOG" | sed 's/^/    /'
      printf '    %s...（%s 行省略）...%s\n' "$c_dim" "$(( $(wc -l < "$LOG") - 40 ))" "$c_off"
      tail -20 "$LOG" | sed 's/^/    /'
      # 失敗は省略した中ほどに埋もれるので、一覧にする。
      if grep -q '✗' "$LOG"; then
        printf '    %s失敗:%s\n' "$c_red" "$c_off"
        # 次の行にある理由も出す。
        grep -A2 '✗' "$LOG" | sed 's/^/      /'
      fi
    else
      sed 's/^/    /' "$LOG"
    fi
    failed+=("$label")
  fi
  : > "$LOG"
}

syntax() {
  local f
  for f in scripts/*.sh hooks/*.sh; do bash -n "$f" || return 1; done
  # macOS の bash 3.2 で動かない構文を探す。パターン自体を含むこのファイルは除く。
  ! grep -rqE --exclude=check.sh \
    '^[^#]*\b(mapfile|readarray)\b|declare -A|\$\{[a-zA-Z_]+\^\^\}|\$\{[a-zA-Z_]+,,\}' scripts/ hooks/ || return 1

  # UTF-8 ロケールの bash 3.2 は、${} で囲まない変数の直後の全角文字を変数名に取り込み、unbound variable で落ちる。
  # macOS の grep に -P が無いので perl を使う。`close ARGV if eof` はファイルごとに行番号を戻す。
  local mb
  mb="$(perl -ne 'close ARGV if eof; next if /^\s*#/; print "$ARGV:$.\n" if /\$[A-Za-z_]\w*[^\x00-\x7F]/' \
        scripts/*.sh hooks/*.sh 2>/dev/null)"
  if [[ -n "$mb" ]]; then
    printf '変数展開の直後にマルチバイト文字がある。${var} と波括弧で囲むこと:\n%s\n' "$mb"
    return 1
  fi
  return 0
}

# 一括置換してよいファイルを出す。`perl -pi` はシンボリックリンクを通常ファイルに置き換え、CLAUDE.md を壊す。
#
#   for f in $(scripts/check.sh --rewritable); do perl -pi -e '...' "$f"; done
rewritable() { git ls-files | while read -r f; do [[ -f "$f" && ! -L "$f" ]] && printf '%s\n' "$f"; done; }
[[ "${1:-}" == "--rewritable" ]] && { rewritable; exit 0; }

# スイートは `bash <file>` で呼ぶので、+x が落ちても他の検査では気づけない。
executable_bits() {
  local bad
  bad="$(git ls-files -s scripts/*.sh hooks/*.sh | awk '$1!="100755"{print $4}')"
  [[ -z "$bad" ]] && return 0
  printf '実行可能になっていない（mode は 100755 であること）:\n%s\n' "$bad"
  return 1
}

symlink_intact() {
  # Claude Code は AGENTS.md を読まないので、リンクでなくなると内容が黙ってずれる。
  [[ "$(git ls-files -s CLAUDE.md | awk '{print $1}')" == "120000" ]] \
    && [[ "$(readlink CLAUDE.md)" == "AGENTS.md" ]]
}

step "シェル構文と bash 4 構文の不使用" syntax
step "CLAUDE.md が AGENTS.md へのリンクのまま" symlink_intact
step "配るスクリプトがすべて実行可能" executable_bits
step "スキルの lint（不変条件、予算、エージェント、上書き範囲）" ./scripts/verify-skills.sh
step "操作順の探索が反例と未完了を成功にしない" node scripts/test-explore-states.mjs
step "同じ決まりが 2 つのファイルに無い" node scripts/check-single-source.mjs
step "決まりの重複の検査が、違反を見逃さない" node scripts/test-single-source.mjs
step "労務・給与の知識が、国ごとに同じ軸と出典を持つ" node scripts/test-domain-labor-payroll.mjs
step "da-review の概要出力の契約" ./scripts/test-da-review-all-overview.sh
step "x-present が壊れたシナリオを撮影前に弾く" ./scripts/test-da-demo-video.sh
step "x-present が壊れた定義と文字のあふれを弾く" ./scripts/test-da-adr-figure.sh

if (( ! FAST )); then
  # インストーラのテストはこのリポジトリ内でスキルを作って消すので、残骸が無いか前後を比べる。
  tree_before="$(git status --porcelain 2>/dev/null)"

  step "worktree ごとに失敗回数を分離する" node scripts/test-worktree-isolation.mjs
  step "verify-gate の振る舞い"    ./scripts/test-verify-gate.sh
  step "編集したセッションのゲートを自動で有効にする" ./scripts/test-auto-arm.sh
  step "lint-hook と lint の範囲" ./scripts/test-lint-hook.sh
  step "インストーラの振る舞い"      ./scripts/test-setup.sh
  step "スクリプトと hook が人の入力を待たない" ./scripts/test-non-interactive.sh

  tree_clean() { [[ "$(git status --porcelain 2>/dev/null)" == "$tree_before" ]]; }
  step "テストが作業ツリーを変更していない" tree_clean
fi

echo
if (( ${#failed[@]} )); then
  printf '%s%d 件失敗:%s %s\n' "$c_red" "${#failed[@]}" "$c_off" "${failed[*]}"
  exit 1
fi
printf '%s✓ すべての検査に合格%s%s\n' "$c_green" "$( (( FAST )) && printf '（--fast のため、動作のテストは省略）')" "$c_off"
