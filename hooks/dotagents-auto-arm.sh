#!/usr/bin/env bash
# 編集後の hook。プロファイルのあるリポジトリを編集したら、そのセッションの検証ゲートを有効にする。
#
# ゲートは /da-verify が掛けない限り何もせず、呼ばれないまま 45 日間 1 度も掛からなかった（決定 54）。
# きっかけをモデルの記憶に任せず、編集という事実に結び付ける。掛け方は `gate.sh arm --auto` が持つ。
#
#   Claude Code / Codex  PostToolUse（Write|Edit|NotebookEdit|Bash。Codex の apply_patch は Edit に当たる）
#   Cursor               afterFileEdit
#
# 作業は決して止めない。掛けられなかった時は trace.log に残す。
# ponytail: Bash は「書き込みらしいコマンド」の直後に更新時刻が新しいファイルを探すだけ。同じコマンドで
# commit まで済ませた変更、ファイルの削除だけの変更、`$(…)` で作った場所への cd は拾えない。漏れが目立つなら PreToolUse で前後を比べる。

set -uo pipefail
command -v node >/dev/null 2>&1 || exit 0
( exec 3<&0 ) 2>/dev/null || exit 0

# 1 行目がセッション、2 行目からが編集されたパス。編集が無ければ何も出さない。
found="$(node -e '
  const fs = require("fs"), path = require("path"), { execFileSync } = require("child_process");
  let p; try { p = JSON.parse(fs.readFileSync(0, "utf8")) } catch { process.exit(0) }
  const cwd = p.cwd || process.cwd(), input = p.tool_input || {};
  const session = String(p.session_id || p.conversation_id || "-").replace(/\s/g, "_");
  const done = (...f) => { process.stdout.write([session, ...f.map((x) => path.resolve(cwd, x))].join("\n") + "\n"); process.exit(0) };
  const named = p.file_path || input.file_path || input.notebook_path;
  if (named) done(named);

  const command = String(input.command || "");
  if (p.tool_name !== "Bash") {
    // Codex の apply_patch はパスを引数ではなくパッチの本文に持つ。
    const m = [...command.matchAll(/^\*\*\* (?:Add|Update|Delete) File: (.+)$/gm)].map((x) => x[1].trim());
    if (m.length) done(...m);
    process.exit(0);
  }
  const quiet = command.replace(/[0-9&]*>\s*(\/dev\/null|&[0-9-])/g, "");
  if (!/>|\b(tee|mv|cp|patch|node|python3?|ruby)\b|\b(sed|perl)\b.*\s-\w*i|\bgit\s+(apply|mv|restore|stash)\b|--(fix|write)\b|:fix\b/.test(quiet)) process.exit(0);
  // 別のリポジトリを `cd <場所> && …` や `git -C <場所> …` で直すことがあるので、その場所も見る。
  const word = `("[^"]*"|\x27[^\x27]*\x27|(?:\\\\.|[^\\s;&|()])+)`, vars = { ...process.env };
  const plain = (w) => (w[0] === "\x27" ? w.slice(1, -1) : (w[0] === "\"" ? w.slice(1, -1) : w.replace(/\\(.)/g, "$1"))
    .replace(/^~(?=\/|$)/, process.env.HOME || "~").replace(/\$\{?(\w+)\}?/g, (_, k) => vars[k] || ""));
  const dirs = [cwd];
  for (const m of command.matchAll(new RegExp(`(?:^|[\\s;&|(])(?:(\\w+)=|cd\\s+|git\\s+-C\\s+)${word}`, "g"))) {
    if (m[1]) vars[m[1]] = plain(m[2]);
    else dirs.push(path.resolve(cwd, plain(m[2])));
  }
  const since = Date.now() - (p.duration_ms == null ? 10000 : Number(p.duration_ms) + 2000), roots = new Set(), hits = [];
  for (const dir of new Set(dirs)) try {
    const git = (...a) => execFileSync("git", ["-C", dir, ...a], { encoding: "utf8", stdio: ["ignore", "pipe", "ignore"] });
    const root = git("rev-parse", "--show-toplevel").replace(/\n$/, "");
    if (roots.has(root)) continue;
    roots.add(root);
    const files = (git("-C", root, "diff", "-z", "--name-only", "HEAD") + git("-C", root, "ls-files", "-z", "-o", "--exclude-standard")).split("\0").filter(Boolean);
    const hit = files.map((f) => path.join(root, f)).find((f) => { try { const s = fs.statSync(f); return Math.max(s.mtimeMs, s.ctimeMs) >= since } catch { return false } });
    if (hit) hits.push(hit);
  } catch {}
  if (hits.length) done(...hits);
' 2>/dev/null)"
[[ -n "$found" ]] || exit 0
session="$(sed -n 1p <<<"$found")"
# 複製元の隣か、インストール時に記録したチェックアウトの gate.sh を使う。
gate_sh="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../scripts/gate.sh"
[[ -f "$gate_sh" ]] || gate_sh="$(node -e 'try { console.log(require(process.env.HOME + "/.claude/.dotagents-managed.json").repo + "/scripts/gate.sh") } catch {}' 2>/dev/null)"

armed=""
while IFS= read -r file; do
  root="$(git -C "$(dirname "$file")" rev-parse --show-toplevel 2>/dev/null)" || continue
  [[ "$root" == "$armed" ]] && continue
  # 無視されるファイル（メモや生成物）は、どのチェックも見ない。
  git -C "$root" check-ignore -q "$file" 2>/dev/null && continue
  armed="$root"
  if ! err="$(bash "$gate_sh" arm --auto "$session" "$root" 2>&1 >/dev/null </dev/null)"; then
    gate_dir="${DOTAGENTS_GATE_DIR:-$HOME/.claude/.dotagents-gate}"
    mkdir -p "$gate_dir" 2>/dev/null
    printf '%s\t%s\t%s\t%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "auto-arm" "$root" \
      "ゲートを有効にできなかった: $(tr '\n' ' ' <<<"$err")" >> "$gate_dir/trace.log" 2>/dev/null
  fi
done < <(sed 1d <<<"$found")
exit 0
