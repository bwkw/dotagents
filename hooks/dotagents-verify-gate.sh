#!/usr/bin/env bash
# Stop hook。リポジトリ自身のチェックが失敗している間、ターンを終わらせない。
#
# 番兵（~/.claude/.dotagents-gate/<slug>/ACTIVE）が無ければ何もしない。作るのは /da-verify（手動）と編集後の hook
# （自動。隣に AUTO を置く）。常時有効にすると、質問だけのセッションでも毎回テストが走る。
#
#   Claude Code・Codex  exit 2 だけがターンを止め、stderr がエージェントに渡る。exit 1 では止まらない。
#                       Codex では exit 0 の時に stdout へ平文を出してはならない。
#   Cursor              止められない。{"followup_message": "..."} が自動送信され、作業が続く。
#                       loop_limit（既定 5）で頭打ちになる。

set -uo pipefail

# 判断はすべて node を通す。GUI から起動したエージェントの PATH には無いことがあるので、最初に確かめる。
GATE_NODE_MISSING=0
command -v node >/dev/null 2>&1 || GATE_NODE_MISSING=1

# `gate.sh verify` だけが設定する。チェックは実行するが、試行回数も verdict も heartbeat も変えない。
GATE_DRY="${DOTAGENTS_GATE_DRY:-0}"
[[ "$GATE_DRY" == "1" ]] || GATE_DRY=0

GATE_DIR="${DOTAGENTS_GATE_DIR:-$HOME/.claude/.dotagents-gate}"
TRACE="$GATE_DIR/trace.log"

trace() { gate_trace "$@"; }

# >>> dotagents:gate-shared -- byte-identical in scripts/gate.sh and hooks/dotagents-verify-gate.sh.
# 不変条件 4（hook は消えうるパスに依存しない）のため、lib から source せず複製する。一致は verify-skills.sh が検査する。
#
# ゲートの有無は共有の git ディレクトリで引き、linked worktree にも継がせる。試行回数と委任の記録は
# worktree ごとに持つ。
gate_abs() { # <dir> <rev-parse-flag> -> 絶対パス。決められなければ空
  local d="$1" f="$2" p
  p="$(git -C "$d" rev-parse --path-format=absolute "$f" 2>/dev/null || true)"
  case "$p" in /*) printf '%s' "$p"; return 0 ;; esac
  # git < 2.31 には --path-format が無く、素の --git-common-dir は相対で返る。`cd ""` は失敗せず
  # 別の場所を返すので、空なら推測しない。
  p="$(git -C "$d" rev-parse "$f" 2>/dev/null || true)"
  [[ -n "$p" ]] || return 0
  case "$p" in /*) printf '%s' "$p"; return 0 ;; esac
  ( cd "$d" 2>/dev/null && cd "$p" 2>/dev/null && pwd ) || true
}

gate_common_dir() { gate_abs "$1" --git-common-dir; }

# worktree の名前と衝突しないよう、主作業ツリーは別の名前空間に置く。
gate_worktree_key() { # <dir> -> 状態の相対パス
  local g c
  g="$(gate_abs "$1" --git-dir)"
  c="$(gate_abs "$1" --git-common-dir)"
  if [[ -n "$g" && -n "$c" && "$g" != "$c" ]]; then
    printf 'linked/%s' "${g##*/}"
  else
    printf 'primary'
  fi
}

state_dir_for() { # <armed-dir> <dir>
  local key old
  key="$(gate_worktree_key "$2")"
  if [[ "$key" == linked/* && ! -d "$1/$key" ]]; then
    old="$1/wt/${key#linked/}"
    # 旧配置の状態があれば使い続ける。旧 main と同じ実体なら、どの作業ツリーのものか決められない。
    if [[ -d "$old" && ! "$old" -ef "$1/wt/main" ]]; then
      printf '%s' "$old"
      return
    fi
  fi
  printf '%s/%s' "$1" "$key"
}

# trace.log は「何も起きなかった」と「動かなかった」を見分けるための記録。gate.sh の操作も残す。
gate_trace() { # <who> <where> <what>
  [[ -d "$GATE_DIR" ]] || return 0
  local trace="$GATE_DIR/trace.log" tmp
  printf '%s\t%s\t%s\t%s\n' \
    "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "${1:-?}" "${2:-?}" "${3:-}" >> "$trace" 2>/dev/null || true
  # 同時に終わった 2 ターンが行を失わないよう、PID 付きの一時ファイルから rename する。
  if [[ "$(wc -l < "$trace" 2>/dev/null || echo 0)" -gt 200 ]]; then
    tmp="$trace.trim.$$"
    tail -100 "$trace" > "$tmp" 2>/dev/null && mv -f "$tmp" "$trace" 2>/dev/null || rm -f "$tmp" 2>/dev/null
  fi
  return 0
}

# 時刻は mtime ではなくファイルの中身に持つ。`touch -t` の計算が BSD と GNU で違うため。
# DOTAGENTS_GATE_NOW はテスト専用。
gate_now() {
  local n="${DOTAGENTS_GATE_NOW:-}"
  case "$n" in ''|*[!0-9]*) date +%s ;; *) printf '%s' "$n" ;; esac
}

# 長い無人実行より長く、一晩より短い値として選んだ。
gate_ttl_seconds() {
  local h="${DOTAGENTS_GATE_TTL_HOURS:-12}"
  case "$h" in ''|*[!0-9]*) h=12 ;; esac
  printf '%s' $(( h * 3600 ))
}

# 最後にターンが終わってからの秒数。掛けた時点から数えると、長い無人実行の途中でゲートが黙って開く。
# heartbeat が無ければ空を返す。無限のアイドルと扱うと、掛けたばかりのゲートを追い出す。
gate_idle_seconds() { # <armed-dir>
  local hb now
  hb="$(cat "$1/HEARTBEAT" 2>/dev/null || true)"
  case "$hb" in ''|*[!0-9]*) return 0 ;; esac
  now="$(gate_now)"
  printf '%s' $(( now - hb ))
}

gate_touch_heartbeat() { # <armed-dir>
  local tmp="$1/HEARTBEAT.tmp.$$"
  gate_now > "$tmp" 2>/dev/null && mv -f "$tmp" "$1/HEARTBEAT" 2>/dev/null || rm -f "$tmp" 2>/dev/null
  return 0
}

# 終わったことをファイルで残す。ACTIVE を消すだけだと、一度も掛けなかった場合と区別できない。
# 1 行 1 フィールド: 1 時刻 2 理由 3 チェック ID 4 試行回数 5 終了コード 6 エージェント 7 コマンド 8 以降 出力
gate_write_verdict() { # <dir> <reason> <check> <attempts> <exit> <agent> <command> [output]
  local d="$1" tmp="$1/VERDICT.tmp.$$"
  {
    date -u +%Y-%m-%dT%H:%M:%SZ
    printf '%s\n%s\n%s\n%s\n%s\n' "${2:--}" "${3:--}" "${4:-0}" "${5:--}" "${6:--}"
    # 各フィールドは行番号で引くので、改行を含むコマンドは 1 行に潰す。
    printf '%s' "${7:--}" | tr '\n' ' '
    printf '\n%s\n' "${8:-}"
  } > "$tmp" 2>/dev/null && mv -f "$tmp" "$d/VERDICT" 2>/dev/null || rm -f "$tmp" 2>/dev/null
  return 0
}

# trace.log は 200 行で切り詰めるので、残すべき verdict は切り詰めない別ファイルに書く。
gate_log_verdict() { # <root> <reason> <detail>
  printf '%s\t%s\t%s\t%s\n' \
    "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "${1:--}" "${2:--}" "${3:-}" \
    >> "$GATE_DIR/verdicts.log" 2>/dev/null || true
  return 0
}

# ゲートを無効にし、回収したルートを出力する。`status` が持ち主と理由を答えられるよう ROOT と VERDICT は残す。
gate_expire() { # <armed-dir> <idle-seconds>
  local d="$1" idle="${2:-0}" root ttl
  root="$(cat "$d/ROOT" 2>/dev/null || true)"
  [[ -n "$root" ]] || root="$(cat "$d/ACTIVE" 2>/dev/null || true)"
  ttl="$(gate_ttl_seconds)"
  [[ -n "$root" ]] && printf '%s' "$root" > "$d/ROOT" 2>/dev/null
  gate_write_verdict "$d" expired - 0 - - - \
"最後のターンから $(( idle / 3600 ))h 経ったので、ゲートを自動で無効にした（期限 $(( ttl / 3600 ))h）。
ゲートを有効にしたセッションが、無効にせずに終わった。この記録はチェックの結果ではなく、
ゲートが止めるのをやめたことだけを示す。作業が検証済みという意味ではない。"
  rm -f "$d/ACTIVE" "$d/AUTO" "$d/BASE"
  printf '%s' "$root"
}
# <<< dotagents:gate-shared

# hook は ~/.claude/hooks にコピーされるので、リポジトリの場所はマニフェストから引く。DOTAGENTS_PROFILES はテスト用。
PROFILES="${DOTAGENTS_PROFILES:-}"
if [[ -z "$PROFILES" ]]; then
  PROFILES="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../profiles"
  if [[ ! -d "$PROFILES" ]]; then
    PROFILES="$(node -e '
      try { console.log(require(process.env.HOME+"/.claude/.dotagents-managed.json").repo + "/profiles") } catch {}
    ' 2>/dev/null)"
  fi
fi

shopt -s nullglob
active=("$GATE_DIR"/*/ACTIVE)
if (( ${#active[@]} == 0 )) && (( GATE_DRY )); then
  # dry 実行は、番兵が無くてもチェックを動かす。
  :
elif (( ${#active[@]} == 0 )); then
  trace "?" "$PWD" "呼ばれたが、有効なゲートが無いので通した"
  exit 0
fi

# node が無いと、番兵がこのリポジトリのものか判定できない。「他所のもの」とみなして通さず、ここで止める。
if [[ "$GATE_NODE_MISSING" == "1" ]]; then
  {
    echo "[dotagents] 検証ゲートには node が要るが、PATH に見つからない。何も検査できない。"
    echo
    echo "有効なゲートはあるが、node が無いとこの hook はどのリポジトリのゲートかさえ判定できない。"
    echo "作業の内容ではなく、ゲートを動かす環境の不具合。エージェントの PATH を直すか、ゲートを無効にすること。"
    echo "通過とみなさないこと。"
  } >&2
  exit 2
fi

# fd 0 が閉じていると、bash はコマンド置換のパイプに fd 0 を割り当て、`cat` が自分の出力を読んで止まる。
# タイムアウトで殺された hook はターンを止めないので、先に fd 3 へ複製する。サブシェルで試すのは、
# コマンド無しの `exec` のリダイレクトがシェル全体に残り、以後の stderr まで捨てるため。
if ( exec 3<&0 ) 2>/dev/null; then
  exec 3<&0
else
  trace "?" "$PWD" "読める stdin が無い。ペイロードを空として扱う"
  exec 3</dev/null
fi
# 止められるのは exit 2 だけなので、`set -u` などによる想定外の終了は trap で exit 2 に変える。
# 壊れたまま「このリポジトリのものではない」と結論しないよう、ペイロードの解析より前に入れる。
agent="claude"
cwd="$PWD"
slug_dir=""
_gate_work=""
gate_on_exit() {
  local code=$?
  [[ -n "$_gate_work" ]] && rm -f "$_gate_work" "$_gate_work.fail" "$_gate_work.out" "$_gate_work.timeout"
  # verify では、検証失敗の exit 1 をそのまま返す。
  (( GATE_DRY )) && return "$code"
  # Cursor は止められないので変換しない。
  if [[ "$code" != "0" && "$code" != "2" && "$agent" != "cursor" ]]; then
    trace "$agent" "$cwd" "CRASHED（status ${code}）。block に変換した"
    {
      echo "[dotagents] 検証ゲートが想定外に終了した（status ${code}）。このリポジトリのチェックが"
      echo "通るかは分からない。"
      echo
      echo "作業の内容ではなく、ゲートの不具合。ただし止められるのは exit 2 だけで、他の status なら何も"
      echo "検査しないままターンが終わっていた。通過とみなさず、ゲートが壊れたと報告すること${slug_dir:+。または $slug_dir のゲートを無効にすること}。"
    } >&2
    exit 2
  fi
}
trap gate_on_exit EXIT

payload="$(cat <&3)"
exec 3<&-

# Cursor は loop_count か status を送り、cwd を送らない。
# 空白を含む cwd が後ろの列をずらすと算術が落ちてゲートが開くので、1 行 1 フィールドで出す。
_fields="$(printf '%s' "$payload" | node -e '
  let s = ""; process.stdin.on("data", d => (s += d)).on("end", () => {
    let p = {}; try { p = JSON.parse(s) } catch {}
    const cursor = "loop_count" in p || ("status" in p && !("cwd" in p));
    const n = Number(p.loop_count);
    // サブエージェントの完了はターンの終わりではない。Claude Code は登録された Stop hook を
    // サブエージェントでは SubagentStop に変えるので、この hook はそこでも発火する。イベント名が
    // 無くても agent_id はある。ここにアポストロフィを書かないこと。スクリプト全体がシェルの
    // シングルクォート引数の中にあり、1 つで閉じてスクリプトの文面が出力に漏れる。
    const sub = p.hook_event_name === "SubagentStop" || "agent_id" in p ? "1" : "0";
    process.stdout.write([
      cursor ? "cursor" : "claude",
      p.cwd || "-",
      Number.isFinite(n) ? String(Math.trunc(n)) : "0",
      p.stop_hook_active ? "1" : "0",
      sub,
      String(p.agent_type || "-"),
      String(p.session_id || p.conversation_id || "-").replace(/\s/g, "_"),
    ].join("\n") + "\n");
  });
' 2>/dev/null)"

agent="$(sed -n 1p <<<"$_fields")"
cwd="$(sed -n 2p <<<"$_fields")"
loop_count="$(sed -n 3p <<<"$_fields")"
stop_active="$(sed -n 4p <<<"$_fields")"
is_subagent="$(sed -n 5p <<<"$_fields")"
agent_type="$(sed -n 6p <<<"$_fields")"
session="$(sed -n 7p <<<"$_fields")"
[[ "$is_subagent" == "1" ]] || is_subagent=0
[[ -n "$agent_type" ]] || agent_type="-"

# 下の算術が落ちないよう、loop_count は数値に限る。
[[ -n "$agent" ]] || agent="claude"
[[ "$loop_count" =~ ^[0-9]+$ ]] || loop_count=0
[[ "$stop_active" == "1" ]] || stop_active=0

# Cursor では cwd が渡されず、この hook の cwd もワークスペースではない。$PWD を確かな値として扱わない。
cwd_known=1
if [[ "$cwd" == "-" || -z "$cwd" ]]; then
  cwd_known=0
  cwd="$PWD"
fi

# 自動のゲートは編集したセッションだけに効かせる。セッションが分からない時は外さず、下の照合に任せる。
all_active=("${active[@]+"${active[@]}"}")
if [[ -n "$session" && "$session" != "-" ]]; then
  active=()
  for _sentinel in ${all_active[@]+"${all_active[@]}"}; do
    _d="$(dirname "$_sentinel")"
    [[ -e "$_d/AUTO" ]] && ! grep -qxF -- "$session" "$_d/AUTO" 2>/dev/null && continue
    active+=("$_sentinel")
  done
fi

# Cursor には、次のユーザーターンとして自動送信されるメッセージで伝える。
# $2 はチェックの ID が決まる前にも渡すので、グローバルから読まず引数で受ける。
emit_cursor_followup() { # $1 = メッセージ, $2 = 何が赤か（トレース用）
  if [[ "$loop_count" -ge 3 ]]; then
    trace "$agent" "$cwd" "loop_count=$loop_count なので、メッセージを送るのをやめた（${2:-ゲート} は失敗したまま）"
    printf '%s' '{}'
    exit 0
  fi
  trace "$agent" "$cwd" "作業を続けるよう促すメッセージを送った（${2:-ゲート} が失敗。Cursor では止められない）"
  # ユーザーのメッセージとして送られるので、hook の発言だと明記する。
  {
    echo "[dotagents] 検証ゲートからの自動メッセージ。これはユーザーが書いたものではなく、"
    echo "ユーザーが止めるよう頼んだのでもない。チェックが失敗しているため hook が止めた。"
    echo
    printf '%s\n' "$1"
  } | node -e '
    let s = ""; process.stdin.on("data", d => (s += d)).on("end", () => {
      process.stdout.write(JSON.stringify({ followup_message: s.trimEnd() }));
    });
  '
  exit 0
}

block() {
  local _what="${2:-ゲート}"
  if [[ "$agent" == "cursor" ]]; then
    # loop_limit より前に注入をやめ、Cursor の予算を使い切らない。
    emit_cursor_followup "$1" "$_what"
  fi
  # エージェントはターンを終えないとユーザーに届かない。止め続けると閉じ込めるので、再入時は赤のまま制御を返す。
  if [[ "$stop_active" == "1" ]]; then
    trace "$agent" "$cwd" "RELEASED: $_what が失敗したまま、ターンの終了を許可した"
    {
      printf '[dotagents] %s\n' "$1"
      echo
      echo "ユーザーに報告できるよう、このターンは終了を許可する。上のチェックはまだ失敗している。"
      echo "ゲートは有効なまま。どのチェックが失敗していて、何が必要かをはっきり伝えること。"
      echo "これは hook の発言で、ユーザーの発言ではない。"
    } >&2
    exit 0
  fi
  trace "$agent" "$cwd" "BLOCKED ($_what)"
  printf '[dotagents] %s\n' "$1" >&2
  exit 2
}

# DOTAGENTS_GATE_REPORT がパスを指す時だけ JSON を書く。`ran` はコマンドを実際に実行したチェックの数。
# `profile` などの代入より前にも呼ばれるので、`set -u` で落ちないよう `${var:-}` で読む。
write_gate_report() {
  [[ -n "${DOTAGENTS_GATE_REPORT:-}" ]] || return 0
  node -e '
    const [out, profile, ran, skipped, changed, passed] = process.argv.slice(1);
    // "<id>:<reason>" の組。ID にコロンが入っても残るよう、最後のコロンで分ける。
    const skips = skipped.split("\n").filter(Boolean).map((s) => {
      const i = s.lastIndexOf(":");
      return i < 0 ? { id: s, reason: "unknown" } : { id: s.slice(0, i), reason: s.slice(i + 1) };
    });
    require("fs").writeFileSync(out, JSON.stringify({
      profile: profile || null,
      changed_files: Number(changed),
      ran: Number(ran),
      checked: Number(ran) > 0,
      skipped: skips,
      passed: passed.split("\n").filter(Boolean),
    }));
  ' "$DOTAGENTS_GATE_REPORT" "${profile:-}" "${gate_ran:-0}" "${gate_skipped:-}" \
    "$(printf '%s' "${changed_root:-}" | grep -c . || true)" "${gate_passed:-}" 2>/dev/null || true
}

# 自動のゲートを通すが、検証済みとは言えない時に使う。exit 0 の stdout は JSON だけが許される。
# Cursor には伝える手段が無く、トレースにだけ残る。
pass_unverified() {
  trace "$agent" "$cwd" "passed（未検証）: $1"
  if [[ "$agent" == "cursor" ]]; then printf '%s' '{}'; exit 0; fi
  node -e 'process.stdout.write(JSON.stringify({ systemMessage: "[dotagents] 未検証: " + process.argv[1] }))' "$1"
  exit 0
}

# 緑になったセッションの分だけ外す。検査中に別のセッションが編集していることがあるので、残りがいれば番兵を残す。
release_auto() {
  [[ -e "$slug_dir/AUTO" ]] || return 0   # 検査中に手動へ切り替わった
  local rest; rest="$(grep -vxF -- "$session" "$slug_dir/AUTO" 2>/dev/null)"
  if [[ -n "$rest" && "$session" != "-" ]]; then printf '%s\n' "$rest" > "$slug_dir/AUTO"; return; fi
  rm -f "$slug_dir/ACTIVE" "$slug_dir/AUTO" "$slug_dir/BASE" "$slug_dir/ARMED_AT" "$slug_dir/HEARTBEAT"
}

pass() {
  trace "$agent" "$cwd" "passed${1:+: $1}"
  if (( GATE_DRY )); then
    # 「緑」と「検査するものが無かった」を区別できるように出す。
    write_gate_report
    printf 'gate: nothing blocking%s\n' "${1:+ -- $1}"
    exit 0
  fi
  [[ "$agent" == "cursor" ]] && printf '%s' '{}'
  exit 0
}

# 番兵に書かれたルートで照合する。linked worktree は toplevel が違うので、共有の git ディレクトリでも照合する。
# 掛かりすぎは `disarm` で直せるが、掛かり漏れには気づけない。
gate_repo_root="$(git -C "$cwd" rev-parse --show-toplevel 2>/dev/null || echo "$cwd")"
gate_common="$(gate_common_dir "$cwd")"
slug_dir=""
_auto_dir=""
for _sentinel in ${active[@]+"${active[@]}"}; do
  _armed="$(cat "$_sentinel" 2>/dev/null)"
  [[ -n "$_armed" ]] || continue
  # 自動のゲートは worktree に継がせず、手動があればそちらを優先する（gate.sh の find_marked と同じ）。
  if [[ -e "$(dirname "$_sentinel")/AUTO" ]]; then
    [[ "$_armed" == "$gate_repo_root" ]] && _auto_dir="$(dirname "$_sentinel")"
    continue
  fi
  if [[ "$_armed" == "$gate_repo_root" ]]; then
    slug_dir="$(dirname "$_sentinel")"
    break
  fi
  # リポジトリが移動していたら、上の完全一致だけで判断する。
  if [[ -n "$gate_common" && -d "$_armed" ]]; then
    _armed_common="$(gate_common_dir "$_armed")"
    if [[ -n "$_armed_common" && "$_armed_common" == "$gate_common" ]]; then
      slug_dir="$(dirname "$_sentinel")"
      break
    fi
  fi
done

[[ -n "$slug_dir" ]] || slug_dir="$_auto_dir"

# 作業ディレクトリの外を編集した時や cwd が渡されない時は、このセッションが編集した自動の番兵を使う。
# 複数あれば 1 つずつ検査し、残りは次のターン終了に回す。
if [[ -z "$slug_dir" && "$session" != "-" ]]; then
  for _sentinel in ${active[@]+"${active[@]}"}; do
    [[ -e "$(dirname "$_sentinel")/AUTO" ]] || continue
    slug_dir="$(dirname "$_sentinel")"
    gate_repo_root="$(cat "$_sentinel" 2>/dev/null)"
    cwd="$gate_repo_root"
    trace "$agent" "$cwd" "このセッションの編集で有効になったゲートから、リポジトリを決めた"
    break
  done
fi

# cwd が渡されず、番兵が 1 つだけならそれを採る。Cursor でゲートが働くのはこのため。
if [[ -z "$slug_dir" && "$cwd_known" == "0" && ${#active[@]} -eq 1 ]]; then
  slug_dir="$(dirname "${active[0]}")"
  gate_repo_root="$(cat "${active[0]}" 2>/dev/null)"
  cwd="$gate_repo_root"
  trace "$agent" "$cwd" "有効なゲートが 1 つだけなので、そこからリポジトリを推定した"
fi

# 推測すると、一方を検査して他方について報告しうるので止める。
if [[ -z "$slug_dir" && "$cwd_known" == "0" && ${#active[@]} -gt 1 ]]; then
  block "検証ゲートは、このターンがどのリポジトリについてのものか判定できなかった。

このエージェントは作業ディレクトリを報告せず、${#active[@]} 個のリポジトリでゲートが有効になっている。
作業していないリポジトリのゲートを 'scripts/gate.sh disarm' で無効にし、1 つだけ残すこと。何も検査していない。
通過とみなさないこと。"
fi

# アイドルの番兵を回収する。これから強制する番兵は対象にしない。自分で期限切れにして通すと、ゲートが開く。
# そのため照合の後に置く。
_ttl="$(gate_ttl_seconds)"
for _sentinel in ${all_active[@]+"${all_active[@]}"}; do
  _d="$(dirname "$_sentinel")"
  [[ -n "$slug_dir" && "$_d" == "$slug_dir" ]] && continue
  _idle="$(gate_idle_seconds "$_d")"
  if [[ -z "$_idle" ]]; then
    # heartbeat が無い時は無限のアイドルと扱わず、ここから数え始める。
    gate_touch_heartbeat "$_d"
    continue
  fi
  if (( _idle > _ttl )); then
    _root="$(gate_expire "$_d" "$_idle")"
    trace "$agent" "$cwd" "expired ${_root:-$_d}（最後のターンから $(( _idle / 3600 ))h、期限 $(( _ttl / 3600 ))h）"
    gate_log_verdict "${_root:-$_d}" expired "最後のターンから $(( _idle / 3600 ))h 経ったので、$gate_repo_root のターン終了時に無効にした"
  fi
done

(( GATE_DRY )) || { [[ -n "$slug_dir" ]] && gate_touch_heartbeat "$slug_dir"; }

# dry 実行はゲートを掛ける前の確認にも使うので、番兵が無くても続ける。
if [[ -z "$slug_dir" ]] && ! (( GATE_DRY )); then
  pass "有効なゲートは別のリポジトリのもので、$gate_repo_root のものではない"
fi

# Claude Code は Stop hook をサブエージェントの完了でも呼ぶ。止めると、レビュー役がテストの赤で終われず、
# 試行回数も減る。
if [[ "$is_subagent" == "1" ]]; then
  pass "subagent が完了した（${agent_type}）。ゲートが止めるのはターンの終了で、subagent の完了は止めない"
fi

# このリポジトリに掛かっているので、ここから先の誤動作は通さず止める。
if [[ "$GATE_NODE_MISSING" == "1" ]]; then
  block "検証ゲートには node が要るが、PATH に見つからない。何も検査できない。

作業の内容ではなく、ゲートを動かす環境の不具合。エージェントの PATH を直すか、$slug_dir のゲートを無効にすること。
通過とみなさないこと。"
fi
if [[ -z "$PROFILES" || ! -d "$PROFILES" ]]; then
  block "検証ゲートがプロファイルのディレクトリを見つけられない（探した場所: ${PROFILES:-<unset>}）。

dotagents のチェックアウトが移動したのかもしれない。scripts/setup.sh install を再実行するか、
$slug_dir のゲートを無効にすること。通過とみなさないこと。"
fi
# カウンタは作業ツリーごとに持つ。番兵の無い dry 実行には、読み書きする状態が無い。
state_dir=""
attempts_file=""
delegated_file=""
verdict_file=""
if [[ -n "$slug_dir" ]]; then
  state_dir="$(state_dir_for "$slug_dir" "$cwd")"
  if ! (( GATE_DRY )); then
    mkdir -p "$state_dir" || block "作業ツリーの試行回数を保存できない: $state_dir"
  fi
  attempts_file="$state_dir/attempts.json"
  delegated_file="$state_dir/delegated.json"
  verdict_file="$state_dir/VERDICT"
  # worktree 対応前の委任の記録は、ゲートを掛けた作業ツリーだけのもの。
  if [[ ! -e "$delegated_file" && "$gate_repo_root" == "$(cat "$slug_dir/ACTIVE")" ]]; then
    delegated_file="$slug_dir/delegated.json"
  fi
fi
is_auto=0
[[ -n "$slug_dir" && -e "$slug_dir/AUTO" ]] && is_auto=1
if [[ -f "$verdict_file" ]]; then
  (( is_auto )) && ! (( GATE_DRY )) \
    && pass_unverified "$(sed -n 3p "$verdict_file" 2>/dev/null) を $(sed -n 4p "$verdict_file" 2>/dev/null) 回試して諦めたまま。詳細は $verdict_file"
  pass "以前 $(sed -n 3p "$verdict_file" 2>/dev/null) を $(sed -n 4p "$verdict_file" 2>/dev/null) 回試して諦めている。作業は検証されていない"
fi

# --- プロファイルを解決する

remote="$(git -C "$cwd" remote get-url origin 2>/dev/null || true)"
if [[ -z "$remote" ]]; then
  pass "$cwd に git remote が無い"
fi

profile="$(node -e '
  const fs=require("fs"), path=require("path");
  const [dir, remote] = process.argv.slice(1);
  let hit = null, broken = [];
  let names = [];
  try { names = fs.readdirSync(dir); } catch { process.stdout.write("ERR:unreadable\n"); process.exit(0); }
  for (const f of names) {
    if (!f.endsWith(".json") || f.startsWith("_")) continue;
    // try/catch はファイルごと。ループ全体を囲むと、壊れたプロファイル 1 つが readdir 順で後ろの
    // プロファイルをすべて隠し、それらのリポジトリでゲートが黙って開く。
    try {
      const p = JSON.parse(fs.readFileSync(path.join(dir, f), "utf8"));
      // `remote` は部分文字列 1 つか、そのリスト（どれか 1 つが一致すればよい）。1 つだけだと
      // 所有者を 1 つしか書けず、ゲートの掛かったリポジトリのフォークが何にも一致せず黙って通る。
      // scripts/gate.sh 側のコピーと同一に保つ。食い違うと、向こうはプロファイルを報告し、
      // こちらは見つけられない。
      const pats = p?.match?.remote == null ? [] : [].concat(p.match.remote);
      if (pats.some((s) => typeof s === "string" && s !== "" && remote.includes(s))) {
        hit = path.join(dir, f); break;
      }
    } catch { broken.push(f); }
  }
  if (hit) process.stdout.write(hit + "\n");
  else if (broken.length) process.stdout.write("ERR:broken:" + broken.join(",") + "\n");
' "$PROFILES" "$remote" 2>/dev/null)"

case "$profile" in
  ERR:unreadable)
    block "検証ゲートが $PROFILES を読めず、何も検査できない。
作業の内容ではなく、ゲートの不具合。通過とみなさないこと。" ;;
  ERR:broken:*)
    block "次のプロファイルが正しい JSON ではなく、どれかがこのリポジトリに当てはまるか判定できない: ${profile#ERR:broken:}

$PROFILES の JSON を直すか、$slug_dir のゲートを無効にすること。通過とみなさないこと。" ;;
esac

# 推測したコマンドで止めると、ユーザーがゲートを無視するようになる。
[[ -n "$profile" ]] || pass "$remote に一致するプロファイルが無い"

repo_root="$(git -C "$cwd" rev-parse --show-toplevel 2>/dev/null || echo "$cwd")"
sub="$(node -e 'try{console.log(require(process.argv[1]).cwd||"")}catch{}' "$profile")"
run_dir="$repo_root${sub:+/$sub}"
[[ -d "$run_dir" ]] || run_dir="$repo_root"

# --- ゲートのチェックを実行する
# bash 3.2 に mapfile が無いので、ファイルに書いて `while read` で読む。
# BSD mktemp は `-t x` を接頭辞と扱い、GNU は XXXXXX を要求するので、完全な型で渡す。
work="$(mktemp "${TMPDIR:-/tmp}/dotagents-gate.XXXXXX" 2>/dev/null)"
if [[ -z "$work" || ! -f "$work" ]]; then
  block "検証ゲートが作業用ファイルを作れず、何も検査できない。

作業の内容ではなく、ゲート自体の不具合。続ける前に直すか、$slug_dir のゲートを無効にすること。
通過とみなさないこと。"
fi
# ここで新しく `trap ... EXIT` を書くと上のクラッシュ対策を置き換えるので、同じハンドラに登録する。
_gate_work="$work"

# 実際のテストに足り、止まったチェックがターンを塞がない長さとして選んだ。
GATE_CHECK_TIMEOUT_DEFAULT=120
GATE_TOTAL_TIMEOUT_DEFAULT=300

# 禁止コマンドは hook でも止める。スキルに書いた規則は依頼であって保証ではない。
# 空白を含む語句があるので 1 行 1 つで出す。
forbidden_list="$(node -e '
  try { for (const f of require(process.argv[1]).forbidden || []) if (String(f).trim()) console.log(f) }
  catch {}
' "$profile" 2>/dev/null)"

forbidden_hit() { # <command>
  local phrase
  while IFS= read -r phrase; do
    [[ -n "$phrase" ]] || continue
    [[ "$1" == *"$phrase"* ]] && { printf '%s' "$phrase"; return 0; }
  done <<<"$forbidden_list"
  return 1
}

budget_total="$(node -e '
  try { const v = require(process.argv[1]).timeout_total;
        console.log(Number.isInteger(v) && v > 0 ? v : "") } catch {}
' "$profile" 2>/dev/null)"
case "$budget_total" in ''|*[!0-9]*|0) budget_total=$GATE_TOTAL_TIMEOUT_DEFAULT ;; esac

# 自動のゲートで走らせるのは "auto": true のチェックだけ。毎ターン待てる長さに保つため。残りは /da-verify と
# gate.sh verify が走らせる。
auto_only=0
(( is_auto )) && ! (( GATE_DRY )) && auto_only=1

# タブを含みうる cmd は最後に置く。`read` は残りを最後の変数に入れる。
node -e '
  const p = require(process.argv[1]);
  const dflt = Number(process.argv[2]);
  const autoOnly = process.argv[3] === "1";
  for (const c of p.checks || [])
    if (c.gate && c.agent_may_run && (!autoOnly || c.auto === true)) {
      const t = Number.isInteger(c.timeout) && c.timeout > 0 ? c.timeout : dflt;
      // シェルで回せるよう `paths` は空白で連結する。ここに載せないフィールドは下のループから見えない。
      //
      // 無い時は空文字ではなく "-"。タブは空白文字なので `IFS=$\t read` は連続するタブを潰し、
      // 途中の空フィールドで後ろの列がすべてずれ、コマンドが `pathspec` に入る。
      const paths = Array.isArray(c.paths) && c.paths.length ? c.paths.join(" ") : "-";
      console.log([c.id, t, c.mutates ? "1" : "0", paths, c.cmd].join("\t"));
    }
' "$profile" "$GATE_CHECK_TIMEOUT_DEFAULT" "$auto_only" > "$work"

tree_fingerprint() {
  git -C "$repo_root" -c core.quotePath=false status --porcelain 2>/dev/null
}

# macOS には `timeout` も `gtimeout` も無い。環境変数で動かせる gate_now() ではなく実時間を使う。
run_check() { # <seconds> <command>  -> check_out と check_code を設定する。殺した時は $work.timeout を作る
  local secs="$1" c="$2"
  rm -f "$work.timeout" "$work.out"

  # bash だけを殺すと子（テストの node や dev サーバー）が残るので、プロセスグループごと止める。
  # ゲートの制御変数は子の環境から除く。残すと、このリポジトリのゲートのテストがすべて dry で動いて失敗する。
  node -e '
    const { spawn } = require("node:child_process");
    const fs = require("node:fs");
    const [cwd, cmd, secsRaw, outPath, markPath] = process.argv.slice(1);
    const out = fs.openSync(outPath, "w");
    const env = { ...process.env };
    for (const k of ["DOTAGENTS_GATE_DRY", "DOTAGENTS_GATE_NOW",
                     "DOTAGENTS_GATE_TTL_HOURS", "DOTAGENTS_GATE_MAX_ATTEMPTS"]) delete env[k];

    const child = spawn("bash", ["-c", cmd], { cwd, env, stdio: ["ignore", out, out], detached: true });
    let timedOut = false;
    let hardKill;

    const timer = setTimeout(() => {
      timedOut = true;
      // 殺す前に書く。でないと殺された子の非 0 がチェック自身の失敗と区別できず、「ゲートの時間
      // 切れ」が「チェックが壊れている」と報告される。
      try { fs.writeFileSync(markPath, "") } catch {}
      try { process.kill(-child.pid, "SIGTERM") } catch {}
      hardKill = setTimeout(() => { try { process.kill(-child.pid, "SIGKILL") } catch {} }, 2000);
    }, Number(secsRaw) * 1000);

    child.on("error", () => { clearTimeout(timer); process.exit(127) });
    child.on("exit", (code) => {
      clearTimeout(timer);
      if (hardKill) clearTimeout(hardKill);
      try { fs.closeSync(out) } catch {}
      process.exit(timedOut ? 124 : (code === null ? 128 : code));
    });
  ' "$run_dir" "$c" "$secs" "$work.out" "$work.timeout"
  check_code=$?

  check_out="$(cat "$work.out" 2>/dev/null)"
  rm -f "$work.out"
}

failed_id=""
failed_cmd=""
failed_out=""
failed_code=0
# 後から verdict を読んで区別できるよう、失敗の種類を残す。
failed_kind="red"

# 2 回目でメッセージの段階が上がるので、上限はそれより後に置く。環境変数はテスト用。
max_attempts="${DOTAGENTS_GATE_MAX_ATTEMPTS:-}"
if [[ -z "$max_attempts" ]]; then
  max_attempts="$(node -e '
    try { const v = require(process.argv[1]).max_attempts;
          console.log(Number.isInteger(v) && v > 0 ? v : "") } catch {}
  ' "$profile" 2>/dev/null)"
fi
case "$max_attempts" in ''|*[!0-9]*|0) max_attempts=3 ;; esac

gate_started="$(date +%s)"
unrun=""
# gate_skipped は "<id>:<reason>"、gate_passed は ID を 1 行に 1 つ。ID は空白を含みうるので空白で区切らない。飛ばしたチェックは必ず記録する。
gate_ran=0
nl=$'\n'
gate_skipped=""
gate_passed=""

# 変更集合は 1 回だけ求める。2 回呼ぶと、間にツリーが動いた時に答えが食い違う。
# 自動のゲートは掛けた時の HEAD を基点にし、途中の commit で変更が隠れないようにする。amend や rebase の後は
# 共通の祖先を使う。
gate_diff_base=""
if [[ -s "$slug_dir/BASE" && "$(cat "$slug_dir/ACTIVE" 2>/dev/null)" == "$repo_root" ]]; then
  gate_diff_base="$(git -C "$repo_root" merge-base "$(cat "$slug_dir/BASE")" HEAD 2>/dev/null)"
fi
gate_diff_base="${gate_diff_base:-HEAD}"
git -C "$repo_root" rev-parse --verify --quiet "$gate_diff_base" >/dev/null 2>&1 || gate_diff_base=HEAD
changed_root=""
while IFS= read -r -d '' _f; do
  [[ -n "$_f" ]] || continue
  changed_root="$changed_root$_f"$'\n'
done < <(
  git -C "$repo_root" -c core.quotePath=false diff -z --name-only --diff-filter=d "$gate_diff_base" 2>/dev/null
  git -C "$repo_root" -c core.quotePath=false ls-files -z --others --exclude-standard 2>/dev/null
)

# `/**` で終わるものは接頭辞として、他は bash のパターンとして照合する。
gate_paths_match() { # <改行区切りの変更パス> <空白区切りのパターン> -> 一致したものを出力する
  local paths="$1" pats="$2" f pat
  # `for pat in $pats` はパス名展開で `docs/**` を実在ファイルに変えるので、`read -a` で分ける。
  local -a patarr
  IFS=' ' read -r -a patarr <<<"$pats"
  while IFS= read -r f; do
    [[ -n "$f" ]] || continue
    for pat in "${patarr[@]}"; do
      case "$pat" in
        */\*\*) [[ "$f" == "${pat%/\*\*}"/* ]] && { printf '%s\n' "$f"; break ;} ;;
        *)        [[ "$f" == $pat ]]              && { printf '%s\n' "$f"; break ;} ;;
      esac
    done
  done <<<"$paths"
}

while IFS=$'\t' read -r id secs mutates pathspec cmd; do
  [[ -n "$id" ]] || continue
  case "$secs" in ''|*[!0-9]*|0) secs=$GATE_CHECK_TIMEOUT_DEFAULT ;; esac

  # `paths` はリポジトリルートからの相対。無ければすべての変更を受け持つ。
  applicable="$changed_root"
  [[ "$pathspec" == "-" ]] && pathspec=""
  if [[ -n "$pathspec" ]]; then
    applicable="$(gate_paths_match "$changed_root" "$pathspec")"
    if [[ -z "$applicable" ]]; then
      gate_skipped="${gate_skipped:+$gate_skipped$nl}$id:paths"
      continue
    fi
  fi

  if [[ "$cmd" == *"{files}"* ]]; then
    # 結果はシェルに渡るので、名前ごとにクォートする。しないと `a;touch pwned;b.ts` という名前のファイルが実行される。
    # コマンドは profile の cwd で動くので、パスもそこからの相対にし、外のファイルは落とす。
    files=""
    while IFS= read -r _f; do
      [[ -n "$_f" ]] || continue
      if [[ -n "$sub" ]]; then
        [[ "$_f" == "$sub"/* ]] || continue
        _f="${_f#"$sub"/}"
      fi
      files="$files $(printf '%q' "$_f")"
    done <<<"$applicable"
    # 記録しないと、何も検査していないことが本当の通過と区別できない。
    if [[ -z "${files// /}" ]]; then
      gate_skipped="${gate_skipped:+$gate_skipped$nl}$id:no_files"
      continue
    fi
    cmd="${cmd//\{files\}/${files# }}"
  fi

  # ハーネスの hook タイムアウトで殺されるとターンが終わってしまうので、予算が尽きたら新しいチェックを始めない。
  # 始めたチェックは短くしないため、合計は最大でチェック 1 つ分超える。templates/ のタイムアウトはそれを見込む。
  if (( budget_total - ( $(date +%s) - gate_started ) <= 0 )); then
    unrun="${unrun:+$unrun }$id"
    gate_skipped="${gate_skipped:+$gate_skipped$nl}$id:budget"
    continue
  fi

  # {files} を置換した後の、実際に実行するコマンドで確かめる。
  _forbidden="$(forbidden_hit "$cmd" || true)"
  if [[ -n "$_forbidden" ]]; then
    { printf '%s\n%s\n%s\n' "$id" "$cmd" "forbidden"
      printf '%s' "このコマンドは、このリポジトリで禁じられている。プロファイルの 'forbidden' に \"$_forbidden\" があり、
'$id' チェックはその語句を含むコマンドを実行するところだった。

ゲートはこのコマンドを実行していない。このチェックは何も検査していないので、テストが失敗したと
受け取らないこと。プロファイルの記述が矛盾しているか、このチェックのコマンドを、禁じられたことをしないものに変える必要がある。"
    } > "$work.fail"
    break
  fi

  before=""
  [[ "$mutates" == "1" ]] && before="$(tree_fingerprint)"

  run_check "$secs" "$cmd"
  gate_ran=$((gate_ran + 1))
  out="$check_out"
  code="$check_code"

  # 自動修正のチェックは、成功してもツリーを書き換える。エージェントが知らない変更を示して 1 回だけ止め、戻さない。
  if [[ "$mutates" == "1" && $code -eq 0 && "$(tree_fingerprint)" != "$before" ]]; then
    { printf '%s\n%s\n%s\n' "$id" "$cmd" "mutated"
      printf '%s' "'$id' チェックが実行中に作業ツリーを変更した。

成功しているので壊れてはいない。ただし、いまのファイルの内容は、自分が書いた時のままではない。
加えられた変更を確認してから、もう一度ターンを終えること。直すものが残っていなければ、この
チェックは通り、ゲートはもう止めない。

現在の作業ツリー:
$(tree_fingerprint)

このチェック自身の出力:
$out"
    } > "$work.fail"
    break
  fi

  if [[ -f "$work.timeout" ]]; then
    { printf '%s\n%s\n%s\n' "$id" "$cmd" "timeout"; printf '%s' "$out"; } > "$work.fail"
    break
  fi
  if [[ $code -ne 0 ]]; then
    # このループを `node ... | while` に変えないこと。本体がサブシェルになり、unrun や gate_ran が失われてゲートが黙って開く。
    { printf '%s\n%s\n%s\n' "$id" "$cmd" "$code"; printf '%s' "$out"; } > "$work.fail"
    break
  fi
  gate_passed="${gate_passed:+$gate_passed$nl}$id"
done < "$work"

if [[ -f "$work.fail" ]]; then
  failed_id="$(sed -n 1p "$work.fail")"
  failed_cmd="$(sed -n 2p "$work.fail")"
  failed_code="$(sed -n 3p "$work.fail")"
  failed_out="$(tail -n +4 "$work.fail")"
  if [[ -f "$work.timeout" ]]; then
    # 終わっていないチェックを失敗と記録しないよう、理由を分ける。
    failed_kind="timeout"
    failed_out="ゲートがこのチェックを止めた。${secs}s でタイムアウトした。
コードが正しいかどうかは分からない。ゲートが制限時間内に検査を終えられなかったことだけを示す。
プロファイルでこのチェックの 'timeout' を上げるか、チェックを速くすること。

止める前に取れた出力:
$failed_out"
  fi
fi

# 実行していないチェックを緑と報告しない。
if [[ -z "$failed_id" && -n "$unrun" ]]; then
  failed_id="gate-budget"
  failed_kind="timeout"
  failed_cmd="（チェック全体の制限時間を使い切った）"
  failed_code="-"
  failed_out="次のゲートのチェックは実行していない: $unrun

ゲートがターン終了ごとに使える時間は最大 ${budget_total}s（timeout_total）。エージェント側の hook の
タイムアウトで強制終了されると、ターンは止まらず、チェックが通ったように見えたまま終わる。それを避けるため、
残りのチェックを始めなかった。

プロファイルの 'timeout_total' を上げるか、scope: changed でチェックを絞るか、遅いチェックを
ゲートの対象から外すこと。"
fi

# ファイルが変わったのに受け持つチェックが 1 つも無ければ止める。`paths` で全部外れた時に緑と言わないため。
# 変更が空なら通す。読むだけのターンを止めると、ゲートが外される。
# 自動のゲートは一部のチェックしか見ないので、受け持つものが無いのは普通のこと。
if (( ! auto_only )) && [[ -z "$failed_id" && "$gate_ran" == "0" && -n "${changed_root//$'\n'/}" ]]; then
  failed_id="gate-nothing-ran"
  skipped_line="${gate_skipped//$nl/, }"
  failed_kind="not_checked"
  failed_cmd="（変更されたファイルを対象にするゲートのチェックが無い）"
  failed_code="-"
  failed_out="paths に当てはまる変更が無いので飛ばしたチェック: ${skipped_line:-（なし）}

変更されたファイル: $(printf '%s' "$changed_root" | tr '\n' ' ')

何も検査していないので、チェックが通ったことにはならない。既存のチェックの paths に
変更されたファイルが含まれていないか、変更されたファイルを対象にするチェックが無い。

この停止の仕組みを消すのではなく、プロファイルを直すこと。これが無いと、チェックを絞って速くしたのか、
何も検査しなくなったのかを見分けられない。"
fi

# --- 委任したチェック

# エージェントが実行できないチェックには、ユーザーが実行した記録を求める。自動では求めない。
if (( ! auto_only )) && [[ -z "$failed_id" ]]; then
  node -e '
    const p = require(process.argv[1]);
    for (const c of p.checks || [])
      if (c.gate && !c.agent_may_run) {
        const paths = Array.isArray(c.paths) && c.paths.length ? c.paths.join(" ") : "-";
        console.log([c.id, paths, c.delegate_reason || ""].join("\t"));
      }
  ' "$profile" > "$work"

  # ここで直接止めないこと。試行回数を通さないと、実行できる人がいない時に永遠に止まる。
  while IFS=$'\t' read -r id pathspec reason; do
    [[ -n "$id" ]] || continue
    # 委任のチェックも `paths` に従う。コマンドは実行していないので `ran` には数えない。
    [[ "$pathspec" == "-" ]] && pathspec=""
    if [[ -n "$pathspec" ]] && [[ -z "$(gate_paths_match "$changed_root" "$pathspec")" ]]; then
      gate_skipped="${gate_skipped:+$gate_skipped$nl}$id:delegated_paths"
      continue
    fi
    if ! grep -qs "\"$id\"" "$delegated_file" 2>/dev/null; then
      failed_id="$id"
      failed_kind="needs_human"
      failed_cmd="（委任。エージェントは実行できない）"
      failed_code="-"
      failed_out="$reason"
      break
    fi
  done < "$work"
fi

# dry 実行はここで終える。この下は状態を書く。
if (( GATE_DRY )); then
  write_gate_report
  if [[ -z "$failed_id" ]]; then
    if (( gate_ran == 0 )); then
      printf 'gate: no gating checks ran (%s)\n' "$gate_repo_root"
    elif [[ -n "$gate_skipped" ]]; then
      printf 'gate: %s check(s) green, others skipped (%s)\n' "$gate_ran" "$gate_repo_root"
    else
      printf 'gate: all gating checks green (%s)\n' "$gate_repo_root"
    fi
    [[ -z "$gate_skipped" ]] || printf '  skipped : %s\n' "${gate_skipped//$nl/, }"
    exit 0
  fi
  {
    printf 'gate: %s\n' "$failed_id"
    printf '  kind    : %s\n' "$failed_kind"
    printf '  command : %s\n' "$failed_cmd"
    printf '  cwd     : %s\n' "$run_dir"
    printf '  exit    : %s\n' "$failed_code"
    echo
    echo "出力:"
    tail -20 <<<"$failed_out" | sed 's/^/  /'
  } >&2
  exit 1
fi

if [[ -z "$failed_id" ]]; then
  node -e 'require("fs").writeFileSync(process.argv[1],"{}\n")' "$attempts_file" 2>/dev/null || true
  if (( is_auto )); then
    release_auto
    auto_unverified=""
    for _sentinel in ${active[@]+"${active[@]}"}; do
      [[ "$(dirname "$_sentinel")" != "$slug_dir" && -e "$(dirname "$_sentinel")/AUTO" ]] || continue
      auto_unverified="${auto_unverified:+$auto_unverified, }$(cat "$_sentinel" 2>/dev/null) の編集（次のターン終了で検査する）"
    done
    [[ -z "$auto_unverified" ]] || pass_unverified "$auto_unverified"
    # 毎ターン画面に出すと読まれなくなるので、残したチェックは記録だけにする。
    pass "自動のチェックを ${gate_ran} 件実行。/da-verify に残したもの: $(node -e '
      const left = (require(process.argv[1]).checks || []).filter((c) => c.gate && !(c.agent_may_run && c.auto === true));
      console.log(left.map((c) => c.id).join(" ") || "なし");
    ' "$profile" 2>/dev/null)"
  fi
  pass "ゲートのチェックはすべて緑"
fi

# --- 止める

# 同時に書くと JSON が途中で切れ、回数が黙って 0 に戻って上限に届かなくなるので、一時ファイルから rename する。
attempts="$(node -e '
  const fs=require("fs"); const [f,id]=process.argv.slice(1);
  let a={}; try{a=JSON.parse(fs.readFileSync(f,"utf8"))}catch{}
  a[id]=(a[id]||0)+1;
  const tmp = f + ".tmp." + process.pid;
  fs.writeFileSync(tmp, JSON.stringify(a,null,2)+"\n");
  fs.renameSync(tmp, f);
  console.log(a[id]);
' "$attempts_file" "$failed_id" 2>/dev/null || echo 1)"
case "$attempts" in ''|*[!0-9]*) attempts=1 ;; esac

failed_detail="$(
  echo "  command : $failed_cmd"
  echo "  cwd     : $run_dir"
  echo "  exit    : $failed_code"
  echo
  echo "出力の末尾 20 行:"
  tail -20 <<<"$failed_out" | sed 's/^/  /'
)"

# block() は再入時に解放するので、上限の判断はその前に置く。後ろだと verdict が書かれない。
if (( attempts >= max_attempts )); then
  gate_write_verdict "$state_dir" "$failed_kind" "$failed_id" "$attempts" "$failed_code" \
    "$agent" "$failed_cmd" "$failed_out"
  gate_log_verdict "$gate_repo_root" "$failed_kind" "$failed_id を $attempts 回試して諦めた"
  trace "$agent" "$cwd" "GAVE UP: $failed_id を $attempts 回試して諦めた ($failed_kind)"

  terminal_msg="$(
    printf 'ゲートは %s チェックを %s 回試して諦めた。\n' "$failed_id" "$attempts"
    echo
    echo "$failed_detail"
    echo
    echo "このゲートは、これ以降はこのチェックでターンを止めない。"
    echo "作業は検証されていない。完了と説明しない、チェックが通ったものとして commit しない、チェックが通ったと書いて PR を"
    echo "出さないこと。どのチェックがまだ失敗していて、何を直せなかったかをはっきり伝えること。"
    echo
    echo "$state_dir/VERDICT に記録した。ゲートを有効にし直すと、試行回数は 0 から数え直す。"
  )"

  # block() を通すと再入時に解放され、諦めたことがモデルに届かない。必ず exit 2 で終える。
  if [[ "$agent" == "cursor" ]]; then
    emit_cursor_followup "$terminal_msg" "$failed_id (諦めた)"
  fi
  {
    printf '[dotagents] %s\n' "$terminal_msg"
    echo
    echo "これは hook の発言で、ユーザーの発言ではない。"
  } >&2
  exit 2
fi

block "$(
  if (( attempts >= 2 )); then
    echo "'$failed_id' チェックが $attempts 回連続で失敗した（試行 ${attempts} / ${max_attempts}）。"
    echo
    echo "その場しのぎの修正を重ねないこと。失敗した試みがコンテキストに溜まるほど、次の修正が成功しにくく"
    echo "なる。試したことと失敗した理由を書き出し、/clear してから、その内容をプロンプトに書いて"
    echo "やり直すこと。"
  else
    echo "ターンを終えられない: '$failed_id' チェックが失敗している（試行 ${attempts} / ${max_attempts}）。"
  fi
  echo
  echo "$max_attempts 回に達するとこのゲートは止めるのをやめ、諦めたことを記録する。"
  echo "そうなっても、チェックが通ったことにはならない。"
  echo
  echo "$failed_detail"
)" "$failed_id"
