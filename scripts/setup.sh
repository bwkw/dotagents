#!/usr/bin/env bash
# dotagents のインストーラ。
#   install [--dry-run] [--no-opinions]     スキルのリンク、hook のコピー、settings のマージ、
#                                          リポジトリから無くなったスキル・hook・エージェントの削除
#     --no-opinions    settings には `hooks` だけをマージし、テレメトリと組み込みスキルの設定
#                      （テンプレートの $opinionKeys にあるキー）は変更しない
#   status                                  インストール済みのものと、それが最新かどうかを表示する
#   doctor                                  不足しているもの、切れたリンク、環境の問題を診断する
#   uninstall [--dry-run]                   このスクリプトでインストールしたものだけを削除する
#
# スキルは編集がすぐ効くようリンクにする。hook はコピーにする。リンクが切れた hook は 127 で終わり、
# Claude Code はそれを「止めない」と扱うので、検査されないまま先へ進む。

set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

AGENTS_SKILLS="$HOME/.agents/skills"
CLAUDE_SKILLS="$HOME/.claude/skills"
CLAUDE_HOOKS="$HOME/.claude/hooks"
# Cursor からは ~/.claude/agents のサブエージェントが見えないので、両方にリンクする。
CLAUDE_AGENTS="$HOME/.claude/agents"
CURSOR_AGENTS="$HOME/.cursor/agents"
# Codex は TOML のエージェントしか読まないので、リンクせず生成する。
CODEX_AGENTS="$HOME/.codex/agents"
CODEX_MARK="# dotagents:generated"
MANIFEST="$HOME/.claude/.dotagents-managed.json"

DRY_RUN=0
WITH_OPINIONS=1

# 絞り込んだ settings の一時ファイル。`set -e` や `die` で途中で抜けても消えるよう trap に任せる。
SETTINGS_SCRATCH=""
trap '[[ -n "$SETTINGS_SCRATCH" ]] && rm -f "$SETTINGS_SCRATCH"' EXIT

# 直接 \~ と書くと、bash 3.2 の置換でバックスラッシュが残る。
TILDE="~"

c_red=$'\033[31m'; c_green=$'\033[32m'; c_yellow=$'\033[33m'; c_dim=$'\033[2m'; c_off=$'\033[0m'
ok()   { printf '%s✓%s %s\n' "$c_green" "$c_off" "$1"; }
warn() { printf '%s!%s %s\n' "$c_yellow" "$c_off" "$1"; }
bad()  { printf '%s✗%s %s\n' "$c_red" "$c_off" "$1"; }
note() { printf '%s  %s%s\n' "$c_dim" "$1" "$c_off"; }
run()  { if (( DRY_RUN )); then note "実行予定: $*"; else "$@"; fi; }
# dry run で「した」と報告しない。
did()  { if (( DRY_RUN )); then note "予定: $1"; else ok "$1"; fi; }

die() { bad "$1"; exit 1; }

skill_names() {
  local d
  for d in "$REPO"/skills/*/; do
    [[ -d "$d" ]] || continue
    local n; n="$(basename "$d")"
    [[ "$n" == _* ]] && continue
    [[ -f "$d/SKILL.md" ]] || { warn "skills/$n に SKILL.md が無い。スキップ" >&2; continue; }
    printf '%s\n' "$n"
  done
}

hook_names() {
  local f
  for f in "$REPO"/hooks/*.sh; do
    [[ -f "$f" ]] || continue
    basename "$f"
  done
}

agent_names() {
  local f
  for f in "$REPO"/agents/*.md; do
    [[ -f "$f" ]] || continue
    local n; n="$(basename "$f" .md)"
    [[ "$n" == _* ]] && continue
    printf '%s\n' "$n"
  done
}

# マニフェストが無いか壊れていれば失敗する。古いものの削除（prune_*）は空として扱い、uninstall はそこで止まる。
manifest_list() {
  node -e 'const m=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8"));(m[process.argv[2]]||[]).forEach(x=>console.log(x))' "$MANIFEST" "$1"
}

# 1 段だけ解決する。`readlink -f` は古い macOS に無い。
link_target() { readlink "$1" 2>/dev/null || true; }

points_at() { [[ -L "$1" && "$(link_target "$1")" == "$2" ]]; }

# --- インストール

link_skill() {
  local name="$1"
  local src="$REPO/skills/$name"

  if [[ -e "$AGENTS_SKILLS/$name" && ! -L "$AGENTS_SKILLS/$name" ]]; then
    bad "$AGENTS_SKILLS/$name は dotagents が作ったものではないディレクトリなので、置き換えない"
    return 1
  fi
  if points_at "$AGENTS_SKILLS/$name" "$src"; then
    note "最新: ~/.agents/skills/$name"
  else
    run ln -sfn "$src" "$AGENTS_SKILLS/$name"
    did "リンク ~/.agents/skills/$name"
  fi

  # Cursor と Codex は ~/.agents/skills を直接読むので、リンクが要るのは Claude Code だけ。
  local dest="$CLAUDE_SKILLS/$name"
  local rel="../../.agents/skills/$name"   # ~/.claude/skills/<n> -> ~/.agents/skills/<n>
  if [[ -e "$dest" && ! -L "$dest" ]]; then
    bad "$dest は dotagents が作ったものではないディレクトリなので、置き換えない"
  elif points_at "$dest" "$rel"; then
    note "最新: ~/.claude/skills/$name"
  else
    run ln -sfn "$rel" "$dest"
    did "リンク ~/.claude/skills/$name"
  fi

}

link_agent() {
  local name="$1"
  local src="$REPO/agents/$name.md"
  local d dir label

  # hook と違ってリンクでよい。切れても general-purpose に落ちるだけで、どのエージェントが動いたかは記録から分かる。
  for dir in "$CLAUDE_AGENTS" "$CURSOR_AGENTS"; do
    d="$dir/$name.md"
    label="${dir/#$HOME/$TILDE}/$name.md"
    if [[ -e "$d" && ! -L "$d" ]]; then
      bad "$d は dotagents が作ったものではないファイルなので、置き換えない"
      return 1
    fi
    if points_at "$d" "$src"; then
      note "最新: $label"
    else
      run ln -sfn "$src" "$d"
      did "リンク $label"
    fi
  done
}

# 先頭行にマーカーの無い同名ファイルは他人のもので、preflight が断る。
gen_codex_agent() {
  local name="$1" dest="$CODEX_AGENTS/$1.toml" want
  if codex_agent_current "$name"; then
    note "最新: ~/.codex/agents/$name.toml"
    return
  fi
  want="$(node "$REPO/scripts/lib/codex-agent.mjs" "$REPO/agents/$name.md")" || return 1
  if (( ! DRY_RUN )); then printf '%s\n' "$want" > "$dest"; fi
  did "生成 ~/.codex/agents/$name.toml"
}

codex_agent_current() {
  [[ -f "$CODEX_AGENTS/$1.toml" && "$(cat "$CODEX_AGENTS/$1.toml")" == "$(node "$REPO/scripts/lib/codex-agent.mjs" "$REPO/agents/$1.md")" ]]
}

is_codex_generated() { [[ -f "$1" ]] && head -1 "$1" | grep -q "^$CODEX_MARK"; }

prune_agents() {
  local current recorded f name dir label
  local dirs=("$CLAUDE_AGENTS" "$CURSOR_AGENTS")
  current="$(agent_names | tr '\n' ' ')"
  recorded="$(manifest_list agents 2>/dev/null | tr '\n' ' ' || true)"

  for dir in "${dirs[@]}"; do
   [[ -d "$dir" ]] || continue
   label="${dir/#$HOME/$TILDE}"
   for f in "$dir"/*.md; do
    # `-e` は切れたリンクで偽になる。それも削除の対象なので `-L` も見る。
    [[ -e "$f" || -L "$f" ]] || continue
    name="$(basename "$f" .md)"
    # このリポジトリを指すリンクか、マニフェストに記録のあるものだけを対象にする。
    if points_at "$f" "$REPO/agents/$name.md" || [[ " $recorded " == *" $name "* ]]; then
      [[ " $current " == *" $name "* ]] && continue
      [[ -L "$f" ]] || { warn "$label/$name.md はシンボリックリンクではないので、削除せずに残す"; continue; }
      run rm -f "$f"
      did "削除 $label/$name.md（リポジトリから無くなったため）"
    fi
   done

  # 記録に無くても、このリポジトリの agents/ を指す切れたリンクは消す。install の間の改名で残る。
   for f in "$dir"/*.md; do
    [[ -L "$f" && ! -e "$f" ]] || continue
    [[ "$(link_target "$f")" == "$REPO/agents/"* ]] || continue
    run rm -f "$f"
    did "削除 $label/$(basename "$f")（リンク先が無いため）"
   done
  done

  for f in "$CODEX_AGENTS"/*.toml; do
    is_codex_generated "$f" || continue
    name="$(basename "$f" .toml)"
    [[ " $current " == *" $name "* ]] && continue
    run rm -f "$f"
    did "削除 ~/.codex/agents/$name.toml（リポジトリから無くなったため）"
  done
}

copy_hook() {
  local f="$1"
  local src="$REPO/hooks/$f"
  local dest="$CLAUDE_HOOKS/$f"
  if [[ -f "$dest" ]] && cmp -s "$src" "$dest"; then
    note "最新: ~/.claude/hooks/$f"
    return
  fi
  run cp "$src" "$dest"
  run chmod +x "$dest"
  did "コピー ~/.claude/hooks/$f"
}

# write_manifest が記録を書き直すと、消えたスキルのリンクを辿れなくなるので、その前に削除する。
prune_skills() {
  local shipped; shipped="$(skill_names)"
  local recorded n q
  recorded="$(manifest_list skills 2>/dev/null || true)"
  for n in $recorded; do
    grep -qxF "$n" <<<"$shipped" && continue
    for q in "$CLAUDE_SKILLS/$n" "$AGENTS_SKILLS/$n"; do
      # 実ディレクトリは他人のもの。
      if [[ -L "$q" ]]; then run rm -f "$q"; did "削除 ${q/#$HOME/$TILDE}（リポジトリから無くなったため）"
      elif [[ -e "$q" ]]; then warn "${q/#$HOME/$TILDE} はシンボリックリンクではないので、削除せずに残す"; fi
    done
  done

  # 記録に無くても、dotagents が作る形のリンクで、リンク先が無いものは消す。
  local l t
  # nullglob は使わない。一致が無い時の文字列は下の `-L` で落ちる。設定が漏れると、他の glob の意味が変わる。
  for l in "$AGENTS_SKILLS"/*; do
    [[ -L "$l" && ! -e "$l" ]] || continue
    t="$(link_target "$l")"
    [[ "$t" == "$REPO/skills/"* ]] || continue
    run rm -f "$l"; did "切れたリンクを削除 ${l/#$HOME/$TILDE}（リンク先がリポジトリから無くなったため）"
  done
  for l in "$CLAUDE_SKILLS"/*; do
    [[ -L "$l" && ! -e "$l" ]] || continue
    t="$(link_target "$l")"
    [[ "$t" == "../../.agents/skills/"* ]] || continue
    run rm -f "$l"; did "切れたリンクを削除 ${l/#$HOME/$TILDE}（~/.agents/skills にリンク先が無いため）"
  done
}

prune_hooks() {
  local shipped; shipped="$(hook_names)"
  local installed f
  # 記録したものだけを削除する。インストールしていないファイルには触らない。
  installed="$(manifest_list hooks 2>/dev/null || true)"
  for f in $installed; do
    if ! grep -qxF "$f" <<<"$shipped"; then
      run rm -f "$CLAUDE_HOOKS/$f"
      did "古い hook を削除 ~/.claude/hooks/$f"
    fi
  done
}

# 対象ごとに残すバックアップの数。
BACKUP_KEEP=3

# 変更前の写しは一時ファイルに取り、対象が実際に変わった時だけバックアップにする。
merge_with_backup() { # <target> <label> <merge command...>
  local target="$1" label="$2"; shift 2
  local pre="" rc=0
  if [[ -f "$target" ]]; then
    pre="$(mktemp "${TMPDIR:-/tmp}/dotagents-pre.XXXXXX" 2>/dev/null)" || pre=""
    [[ -n "$pre" ]] && cp "$target" "$pre"
  fi

  "$@" || rc=$?

  if [[ -n "$pre" ]]; then
    if cmp -s "$pre" "$target"; then
      rm -f "$pre"
      note "$label は変更なし。バックアップは取らない"
    else
      # 同じ秒の install が前のバックアップを上書きしないよう $$ を付ける。
      local backup="$target.dotagents-backup-$(date +%Y%m%d%H%M%S)-$$"
      mv "$pre" "$backup"
      note "バックアップ: ${backup/#$HOME/$TILDE}"
    fi
  fi

  # 変更が無い時も、既存のバックアップを上限まで減らす。
  prune_backups "$target"
  return "$rc"
}

# `ls -1 <glob>` は、nullglob の下で一致が無いとカレントディレクトリの中身を並べ、prune_backups がそれを消す。
backups_of() { local f; for f in "$1".dotagents-backup-*; do [[ -e "$f" ]] && printf '%s\n' "$f"; done; return 0; }

# 名前の時刻は辞書順に並ぶので、逆順にすれば新しい方から残せる。
prune_backups() { # <target>
  local target="$1" f n=0
  while IFS= read -r f; do
    [[ -n "$f" ]] || continue
    n=$((n+1))
    if (( n > BACKUP_KEEP )); then
      run rm -f "$f"
      did "古いバックアップを削除 ${f/#$HOME/$TILDE}"
    fi
  done < <(backups_of "$target" | sort -r)
}

# テンプレートが宣言するキーだけをマージする。他の値には認証情報が入りうるので、読みも書き直しもしない。
# --no-opinions の絞り込みは、2 回のマージに分けないこと。merge-settings.mjs は hook の記録を毎回置き換えるので、
# uninstall の手がかりが消える。
effective_settings_snippet() { # <template> -> path to merge (may be a temp file)
  local tmpl="$1"
  if (( WITH_OPINIONS )); then printf '%s\n' "$tmpl"; return; fi

  local out
  out="$(mktemp "${TMPDIR:-/tmp}/dotagents-settings.XXXXXX" 2>/dev/null)" || out=""
  if [[ -z "$out" ]]; then
    die "一時ファイルを作れないので、settings のマージを中止する（このまま続けると、
--no-opinions で変更しないはずの設定まで書き込むため）。TMPDIR を設定するか、--no-opinions を付けずに実行すること。"
  fi
  SETTINGS_SCRATCH="$out"
  node -e '
    const fs = require("fs");
    const snippet = JSON.parse(fs.readFileSync(process.argv[1], "utf8"));
    // 一覧の置き場はテンプレート 1 か所。ここに写すと更新箇所が 2 つになる。
    const drop = new Set(snippet.$opinionKeys ?? []);
    for (const k of drop) delete snippet[k];
    delete snippet.$opinionKeys;
    fs.writeFileSync(process.argv[2], JSON.stringify(snippet, null, 2) + "\n");
  ' "$tmpl" "$out"
  printf '%s\n' "$out"
}

merge_settings() {
  local tmpl="$REPO/templates/claude.settings.snippet.json"
  local target="$HOME/.claude/settings.json"
  [[ -f "$tmpl" ]] || { note "settings のテンプレート（templates/claude.settings.snippet.json）が無いので、マージしない"; return; }

  local eff; eff="$(effective_settings_snippet "$tmpl")"

  if (( DRY_RUN )); then
    note "実行予定: templates/claude.settings.snippet.json のキーを ~/.claude/settings.json へマージ"
    (( WITH_OPINIONS )) || note "（hook だけをマージする。--no-opinions を付けたので env/skillOverrides は変更しない）"
    node "$REPO/scripts/lib/merge-settings.mjs" --print-keys "$eff" | sed 's/^/    /'
    rm -f "$SETTINGS_SCRATCH"; SETTINGS_SCRATCH=""
    return
  fi

  merge_with_backup "$target" "~/.claude/settings.json" \
    node "$REPO/scripts/lib/merge-settings.mjs" "$eff" "$target" "$MANIFEST"
  rm -f "$SETTINGS_SCRATCH"; SETTINGS_SCRATCH=""
  ok "settings を ~/.claude/settings.json へマージした$( (( WITH_OPINIONS )) || echo '（hook のみ）')"
}

# Codex の hook は Claude Code と同じ形なので、同じスニペットの `hooks` を使う。Cursor は形が違う。
merge_hook_file() { # <cursor|codex> <スニペット> <対象>
  local kind="$1" tmpl="$2" target="$3"
  local label="${target/#$HOME/$TILDE}"
  [[ -f "$tmpl" ]] || return 0
  if (( DRY_RUN )); then
    note "実行予定: hook 項目を $label へマージ"
    return 0
  fi
  mkdir -p "$(dirname "$target")"
  merge_with_backup "$target" "$label" \
    node "$REPO/scripts/lib/merge-settings.mjs" "--$kind" "$tmpl" "$target" "$MANIFEST"
  ok "hook を $label へマージした"
  # Codex は信頼されていない hook を黙って飛ばす。信頼はセキュリティ設定なので、こちらでは変えない。
  [[ "$kind" == codex ]] && warn "Codex は /hooks で信頼するまでこの hook を実行しない。hook の定義が変わるたびに、信頼し直す必要がある"
  return 0
}

write_manifest() {
  (( DRY_RUN )) && return
  local skills hooks agents
  skills="$(skill_names)"; hooks="$(hook_names)"; agents="$(agent_names)"
  node -e '
    const fs=require("fs"), p=process.argv[1];
    let m={}; try { m=JSON.parse(fs.readFileSync(p,"utf8")); } catch {}
    m.repo=process.argv[2];
    const list = (s) => s.split("\n").filter(Boolean);
    m.skills=list(process.argv[3]);
    m.hooks=list(process.argv[4]);
    m.agents=list(process.argv[5]);
    m.updatedAt=new Date().toISOString();
    fs.writeFileSync(p, JSON.stringify(m,null,2)+"\n");
  ' "$MANIFEST" "$REPO" "$skills" "$hooks" "$agents"
}

# 断る可能性のあるものを、何かを書く前に確かめる。途中で止まると、一部だけ入って記録の無い状態が残る。
preflight() {
  local n blocked=0
  while read -r n; do
    [[ -n "$n" ]] || continue
    if [[ -e "$AGENTS_SKILLS/$n" && ! -L "$AGENTS_SKILLS/$n" ]]; then
      bad "$AGENTS_SKILLS/$n は dotagents が作ったものではないディレクトリ"; blocked=1
    fi
    if [[ -e "$CLAUDE_SKILLS/$n" && ! -L "$CLAUDE_SKILLS/$n" ]]; then
      bad "$CLAUDE_SKILLS/$n は dotagents が作ったものではないディレクトリ"; blocked=1
    fi
  done < <(skill_names)
  while read -r n; do
    [[ -n "$n" ]] || continue
    local d
    for d in "$CLAUDE_AGENTS" "$CURSOR_AGENTS"; do
      if [[ -e "$d/$n.md" && ! -L "$d/$n.md" ]]; then
        bad "$d/$n.md は dotagents が作ったものではないファイル"; blocked=1
      fi
    done
    if [[ -e "$CODEX_AGENTS/$n.toml" ]] && ! is_codex_generated "$CODEX_AGENTS/$n.toml"; then
      bad "$CODEX_AGENTS/$n.toml は dotagents が生成したファイルではない"; blocked=1
    fi
  done < <(agent_names)

  (( blocked )) && die "インストールを中止した。何も変更していない。上のパスを移動か削除してから再実行すること。"
  return 0
}

cmd_install() {
  # linked worktree からインストールすると、worktree を消した時にリンクがすべて切れる。環境変数はテスト用。
  if [[ -f "$REPO/.git" && -z "${DOTAGENTS_ALLOW_WORKTREE_INSTALL:-}" ]]; then
    die "$REPO は linked git worktree のようだ。メインのチェックアウトから install を実行すること --
    worktree を消すと、インストールしたスキルのリンクがすべて切れる。"
  fi

  # 途中で落ちて半端な状態を残さないよう、何かを変える前に node を確かめる。
  command -v node >/dev/null || die "node（24 以上）が必要。何も変更していない。"
  local node_version node_major
  node_version="$(node --version 2>/dev/null)" || die "node（24 以上）のバージョンを確認できない。何も変更していない。"
  node_major="${node_version#v}"
  node_major="${node_major%%.*}"
  [[ "$node_major" =~ ^[0-9]+$ ]] && (( node_major >= 24 )) \
    || die "node（24 以上）が必要。現在は ${node_version}。何も変更していない。"

  preflight

  run mkdir -p "$AGENTS_SKILLS" "$CLAUDE_SKILLS" "$CLAUDE_HOOKS" \
    "$CLAUDE_AGENTS" "$CURSOR_AGENTS" "$CODEX_AGENTS"

  local n
  while read -r n; do [[ -n "$n" ]] && link_skill "$n"; done < <(skill_names)
  while read -r n; do [[ -n "$n" ]] && copy_hook  "$n"; done < <(hook_names)
  while read -r n; do [[ -n "$n" ]] && link_agent "$n"; done < <(agent_names)
  while read -r n; do [[ -n "$n" ]] && gen_codex_agent "$n"; done < <(agent_names)

  prune_skills
  prune_hooks
  prune_agents
  merge_settings
  merge_hook_file cursor "$REPO/templates/cursor.hooks.snippet.json" "$HOME/.cursor/hooks.json"
  merge_hook_file codex "$REPO/templates/claude.settings.snippet.json" "$HOME/.codex/hooks.json"
  write_manifest

  echo
  ok "インストール完了$( (( DRY_RUN )) && echo '（dry run。何も変更していない）')"
  note "確認: scripts/setup.sh status"
}

# --- status / doctor

cmd_status() {
  local n missing=0 total=0
  echo "スキル"
  while read -r n; do
    [[ -n "$n" ]] || continue
    total=$((total+1))
    local a="$AGENTS_SKILLS/$n" c="$CLAUDE_SKILLS/$n"
    if [[ -d "$a" && -d "$c" ]]; then
      ok "$n  ${c_dim}（~/.agents に実体、~/.claude からリンク、Cursor は ~/.agents を直接読む）${c_off}"
    else
      local where=""
      [[ -d "$a" ]] || where+=" ~/.agents/skills"
      [[ -d "$c" ]] || where+=" ~/.claude/skills"
      bad "$n  次の場所に無い:$where"; missing=$((missing+1))
    fi
  done < <(skill_names)

  # スキルはリンクなので、未コミットの編集も既に効いている。導入時のハッシュは持たず、git を基準にする。
  echo
  echo "スキル本文と最新コミットの比較"
  if git -C "$REPO" rev-parse --git-dir >/dev/null 2>&1; then
    local drift; drift="$(git -C "$REPO" status --porcelain -- skills/ 2>/dev/null)"
    if [[ -z "$drift" ]]; then
      ok "HEAD と一致 ${c_dim}($(git -C "$REPO" rev-parse --short HEAD 2>/dev/null))${c_off}"
    else
      # スキルの編集中は普通の状態なので、失敗にしない。
      warn "未コミットの変更がある。スキルはリンクなので、次の変更は既に反映されている:"
      while IFS= read -r line; do [[ -n "$line" ]] && note "  $line"; done <<<"$drift"
    fi
  else
    warn "$REPO は git のチェックアウトではないので、スキル本文を最新コミットと比べられない"
  fi

  echo
  echo "hook"
  while read -r n; do
    [[ -n "$n" ]] || continue
    if [[ ! -f "$CLAUDE_HOOKS/$n" ]]; then
      bad "$n  未導入"; missing=$((missing+1))
    elif cmp -s "$REPO/hooks/$n" "$CLAUDE_HOOKS/$n"; then
      ok "$n"
    else
      warn "$n  インストール済みのコピーがリポジトリの内容と違う。更新するには scripts/setup.sh install を実行する"
    fi
  done < <(hook_names)

  echo
  echo "エージェント"
  while read -r n; do
    [[ -n "$n" ]] || continue
    total=$((total+1))
    local where=""
    points_at "$CLAUDE_AGENTS/$n.md" "$REPO/agents/$n.md" && where="claude"
    points_at "$CURSOR_AGENTS/$n.md" "$REPO/agents/$n.md" && where="${where:+$where+}cursor"
    codex_agent_current "$n" && where="${where:+$where+}codex"
    if [[ "$where" == "claude+cursor+codex" ]]; then
      ok "$n  ${c_dim}（~/.claude/agents・~/.cursor/agents・~/.codex/agents）${c_off}"
    elif [[ -n "$where" ]]; then
      warn "$n  $where にしかインストールされていない。ほかの製品からは使えない"; missing=$((missing+1))
    elif [[ -e "$CLAUDE_AGENTS/$n.md" || -e "$CURSOR_AGENTS/$n.md" ]]; then
      warn "$n  同じ名前のファイルがあるが、dotagents が作ったリンクではないので変更しない"
    else
      bad "$n  未導入"; missing=$((missing+1))
    fi
  done < <(agent_names)

  echo
  echo "hook の登録"
  local file who
  for who in "Claude:.claude/settings.json" "Cursor:.cursor/hooks.json" "Codex:.codex/hooks.json"; do
    file="$HOME/${who#*:}"
    for n in "dotagents-japanese-writing:日本語の推敲" "dotagents-verify-gate:Stop ゲート" "dotagents-auto-arm:編集時のゲート自動有効化" "dotagents-lint-skill-frontmatter:frontmatter lint"; do
      if grep -qs "${n%%:*}" "$file"; then ok "${who%%:*} の${n#*:}"; else warn "${who%%:*} の${n#*:}  未登録"; fi
    done
  done
  note "Cursor の stop hook はターンの終了を止められず、作業を続けるよう促すメッセージを送るだけ。Claude Code や Codex と同じ動作にはならない（docs/decisions.md）。"
  note "Codex は /hooks で信頼するまで hook を実行しない。登録済みでも、信頼していなければ検査は行われない。"

  echo
  if (( missing )); then
    bad "$missing 件が不足（スキルとエージェント計 $total 件）"
    return 1
  fi
  ok "$total 件すべて導入済み"
}

cmd_doctor() {
  local problems=0

  # 報告だけして入れない。入れるかは利用者が決める。各名前が README.md にあることは verify-skills.sh が確かめる。
  # dotagents:upstream-flow-skills research grilling writing-plans executing-plans test-driven-development systematic-debugging receiving-code-review using-git-worktrees subagent-driven-development requesting-code-review finishing-a-development-branch verification-before-completion find-bugs
  echo "dotagents の手順から使う外部スキル"
  # 写しを持つとずれるので、上のマーカーを読む。
  local UPSTREAM_FLOW_SKILLS; UPSTREAM_FLOW_SKILLS="$(sed -n 's/^ *# dotagents:upstream-flow-skills //p' "${BASH_SOURCE[0]}")"
  local u umissing=0
  for u in $UPSTREAM_FLOW_SKILLS; do
    [[ -d "$AGENTS_SKILLS/$u" ]] || { umissing=$((umissing+1)); note "不足: /$u"; }
  done
  if (( umissing == 0 )); then
    ok "すべてある"
  else
    warn "$umissing 件がインストールされていない。そのスキルを使う手順は、エラーも出ずに抜ける。インストール方法は README.md を参照"
  fi

  echo
  # プロファイルが無いと、ゲートは何も検査せずに通す。`_` で始まるファイルはテンプレートで、ゲートも除く。
  echo "プロファイル"
  local pn=0 pf
  for pf in "$REPO"/profiles/*.json; do
    [[ -f "$pf" ]] || continue
    case "$(basename "$pf")" in _*) continue ;; esac
    pn=$((pn+1))
  done
  if (( pn > 0 )); then
    ok "$REPO/profiles にプロファイル $pn 件 ${c_dim}（ゲートが検査するのは remote が一致するリポジトリだけ）${c_off}"
  else
    warn "プロファイルが無いので、ゲートはどのリポジトリでも何も検査せずに通す。profiles/_example.*.json をコピーするか、/da-verify を実行すること"
  fi

  echo
  echo "環境"
  [[ -d "$HOME/.claude" ]] && ok "~/.claude あり" || { bad "~/.claude が無い"; problems=$((problems+1)); }
  [[ -d "$HOME/.cursor" ]] && ok "~/.cursor あり" || { warn "~/.cursor が無い。Cursor 側は動かない"; }
  [[ -d "$HOME/.codex" ]] && ok "~/.codex あり" || { warn "~/.codex が無い。Codex 側は動かない"; }
  command -v node >/dev/null && ok "node $(node -v)" || { bad "node が見つからない（settings のマージに必要）"; problems=$((problems+1)); }

  echo
  echo "切れたシンボリックリンク"
  local d found=0
  for d in "$AGENTS_SKILLS"/* "$CLAUDE_SKILLS"/*; do
    [[ -L "$d" ]] || continue
    if [[ ! -e "$d" ]]; then
      bad "${d/#$HOME/$TILDE} -> $(link_target "$d")  （リンク先が無い）"
      found=1; problems=$((problems+1))
    fi
  done
  (( found )) || ok "なし"

  echo
  echo "dotagents のスキルと同じ名前の、別のスキル"
  # 例: npx skills の --copy で入れたスキル。
  found=0
  local ours; ours="$(skill_names)"
  for d in "$CLAUDE_SKILLS"/*; do
    [[ -e "$d" ]] || continue
    local n; n="$(basename "$d")"
    grep -qxF "$n" <<<"$ours" || continue
    [[ -L "$d" ]] || { warn "$n は dotagents が作ったリンクではなく、同じ名前の別のディレクトリ"; found=1; }
  done
  (( found )) || ok "なし"

  echo
  echo "hook が処理をブロックできるか"
  # 止められるのは、Stop/PostToolUse の exit 2 と、PreToolUse の permissionDecision だけ。
  found=0
  local f
  for f in "$REPO"/hooks/*.sh; do
    [[ -f "$f" ]] || continue
    # この 2 つは、作業を止める役割を持たない。
    case "$(basename "$f")" in dotagents-japanese-writing.sh|dotagents-auto-arm.sh) continue ;; esac
    grep -qE 'exit 2|permissionDecision|followup_message' "$f" \
      || { warn "$(basename "$f") に処理をブロックするコードが無い（'exit 2' も permissionDecision も無い）ので、何も止められない"; found=1; }
  done
  (( found )) || ok "ガードレールの hook はすべてブロックできる"

  echo
  (( problems )) && { bad "問題 $problems 件"; return 1; }
  ok "問題なし"
}

# --- アンインストール

cmd_uninstall() {
  [[ -f "$MANIFEST" ]] || die "${MANIFEST/#$HOME/$TILDE} にマニフェスト（インストールの記録）が無い。何を削除すればよいか分からないので中止する"

  local skills hooks agents
  skills="$(manifest_list skills)"
  hooks="$(manifest_list hooks)"
  agents="$(manifest_list agents)"

  local n
  for n in $skills; do
    local p
    for p in "$CLAUDE_SKILLS/$n" "$AGENTS_SKILLS/$n"; do
      # 実ディレクトリは他人のもの。
      if [[ -L "$p" ]]; then run rm -f "$p"; did "削除 ${p/#$HOME/$TILDE}"
      elif [[ -e "$p" ]]; then warn "${p/#$HOME/$TILDE} はシンボリックリンクではないので、削除せずに残す"; fi
    done
  done

  for n in $hooks; do
    [[ -f "$CLAUDE_HOOKS/$n" ]] && { run rm -f "$CLAUDE_HOOKS/$n"; did "削除 ~/.claude/hooks/$n"; }
  done

  for n in $agents; do
    local a d
    for d in "$CLAUDE_AGENTS" "$CURSOR_AGENTS"; do
      a="$d/$n.md"
      if [[ -L "$a" ]]; then run rm -f "$a"; did "削除 ${d/#$HOME/$TILDE}/$n.md"
      elif [[ -e "$a" ]]; then warn "${d/#$HOME/$TILDE}/$n.md はシンボリックリンクではないので、削除せずに残す"; fi
    done
    if is_codex_generated "$CODEX_AGENTS/$n.toml"; then
      run rm -f "$CODEX_AGENTS/$n.toml"; did "削除 ~/.codex/agents/$n.toml"
    fi
  done

  # 変更前の写しも、こちらが作ったものなので消す。
  local t
  for t in "$HOME/.claude/settings.json" "$HOME/.cursor/hooks.json" "$HOME/.codex/hooks.json"; do
    local b
    while IFS= read -r b; do
      [[ -n "$b" ]] || continue
      run rm -f "$b"
      did "削除 ${b/#$HOME/$TILDE}"
    done < <(backups_of "$t")
  done

  if [[ -f "$REPO/templates/claude.settings.snippet.json" ]]; then
    if (( DRY_RUN )); then
      note "実行予定: インストール時に追加した設定を ~/.claude/settings.json から削除"
    else
      node "$REPO/scripts/lib/merge-settings.mjs" --revert "$HOME/.claude/settings.json" "$MANIFEST"
      ok "インストール時に追加した設定を ~/.claude/settings.json から削除した"
    fi
  fi

  local kind
  for kind in cursor codex; do
    t="$HOME/.$kind/hooks.json"
    [[ -f "$t" ]] || continue
    if (( DRY_RUN )); then
      note "実行予定: インストール時に追加した hook 項目を ${t/#$HOME/$TILDE} から削除"
    else
      node "$REPO/scripts/lib/merge-settings.mjs" "--revert-$kind" "$t" "$MANIFEST"
      ok "インストール時に追加した hook 項目を ${t/#$HOME/$TILDE} から削除した"
    fi
  done

  (( DRY_RUN )) || rm -f "$MANIFEST"
  echo
  ok "アンインストール完了$( (( DRY_RUN )) && echo '（dry run。何も変更していない）')"
}

# --- メイン

usage() {
  # 冒頭を最初の '#' だけの行まで出す。usage の途中に '#' だけの行を置くと、そこで切れる。
  sed -n '2,/^#$/p' "${BASH_SOURCE[0]}" | sed '$d; s/^# \{0,1\}//'
  exit "${1:-0}"
}

[[ $# -gt 0 ]] || usage 1
cmd="$1"; shift

for arg in "$@"; do
  case "$arg" in
    --dry-run)       DRY_RUN=1 ;;
    --no-opinions)   WITH_OPINIONS=0 ;;
    -h|--help)       usage ;;
    *) die "不明なオプション: $arg" ;;
  esac
done

case "$cmd" in
  install)   cmd_install ;;
  status)    cmd_status ;;
  doctor)    cmd_doctor ;;
  uninstall) cmd_uninstall ;;
  -h|--help) usage ;;
  *) bad "不明なコマンド: $cmd"; usage 1 ;;
esac
