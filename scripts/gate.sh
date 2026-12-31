#!/usr/bin/env bash
# 検証ゲートを有効・無効にする。
#
#   gate.sh arm [dir]            ゲートを有効にする。チェックが通るまで、このリポジトリのセッションの終了を止める
#   gate.sh arm --auto <session> [dir]  編集したセッションだけを対象に有効にする。編集後の hook が呼ぶ
#   gate.sh disarm [dir]         ゲートを無効にする
#   gate.sh record <check> [dir] エージェントが実行できないチェックを、ユーザーが実行したと記録する
#   gate.sh status [dir]         ゲートが有効か、最後のターンからの時間、記録済みのチェックを表示する
#   gate.sh status --json [dir]  同じ内容を、テストや他のスクリプト向けに JSON で出す
#   gate.sh profile [dir]        origin に一致するプロファイルのパスを出す。一致しなければ空
#   gate.sh verify [--json] [dir] ターンを終えずに、このリポジトリのゲートのチェックをいま実行する
#   gate.sh gc                   セッションが終わった後も有効なまま残っているゲートを無効にする
#
# 有効にするのは /da-verify（手動）と編集後の hook（自動）。番兵（ACTIVE ファイル）にはリポジトリのルートを書き、hook はその中身で
# 照合する。ディレクトリ名で照合すると、2 つの実装の slug がずれた時に黙って別の場所を見る。

set -uo pipefail

GATE_DIR="${DOTAGENTS_GATE_DIR:-$HOME/.claude/.dotagents-gate}"

die() { printf 'gate: %s\n' "$1" >&2; exit 1; }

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

# リポジトリでなければ、そのディレクトリ自身を返す。
repo_root() {
  local d="${1:-$PWD}"
  [[ -d "$d" ]] || die "ディレクトリではない: $d"
  git -C "$d" rev-parse --show-toplevel 2>/dev/null || (cd "$d" && pwd)
}

# 人が読むためのラベルで、どこでもパースしない。worktree がゲートを継ぐので、ブランチ名は入れない。
slug_for() {
  printf '%s' "$(basename "$1")" | tr -cs 'A-Za-z0-9._-' '-' | cut -c1-80
}

# 書かれたルートで探し、無ければ共有の git ディレクトリで探す（worktree がメインのゲートを継ぐため）。
# ROOT は回収後も残り、期限切れのゲートと一度も掛けなかった場合を区別できる。
find_marked() { # <marker-filename> <root>
  local marker="$1" root="$2" f armed common armed_common auto=""
  common="$(gate_common_dir "$root")"
  shopt -s nullglob
  for f in "$GATE_DIR"/*/"$marker"; do
    armed="$(cat "$f" 2>/dev/null)"
    [[ -n "$armed" ]] || continue
    # 自動のゲートは worktree に継がせず、手動があればそちらを優先する。
    if [[ -e "$(dirname "$f")/AUTO" ]]; then
      [[ "$armed" == "$root" ]] && auto="$(dirname "$f")"
      continue
    fi
    [[ "$armed" == "$root" ]] && { dirname "$f"; return 0; }
    # リポジトリが移動していたら、上の文字列一致だけで判断する。
    if [[ -n "$common" && -d "$armed" ]]; then
      armed_common="$(gate_common_dir "$armed")"
      [[ -n "$armed_common" && "$armed_common" == "$common" ]] && { dirname "$f"; return 0; }
    fi
  done
  [[ -n "$auto" ]] && { printf '%s\n' "$auto"; return 0; }
  return 1
}

find_armed() { find_marked ACTIVE "$1"; }
find_ended() { find_marked ROOT   "$1"; }

idle_hours() { # <armed-dir>
  local s; s="$(gate_idle_seconds "$1")"
  [[ -n "$s" ]] || { printf 'unknown'; return; }
  printf '%sh' $(( s / 3600 ))
}

profile_directory() {
  if [[ -n "${DOTAGENTS_PROFILES:-}" ]]; then printf '%s\n' "$DOTAGENTS_PROFILES"; return; fi
  local local_dir
  local_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/profiles"
  if [[ -d "$local_dir" ]]; then printf '%s\n' "$local_dir"; return; fi
  node -e 'try {console.log(require(process.env.HOME + "/.claude/.dotagents-managed.json").repo + "/profiles")} catch {}'
}

matching_profile() { # <プロファイルのディレクトリ> <origin>
  node -e '
    const fs = require("fs"), path = require("path");
    const [dir, remote] = process.argv.slice(1);
    try {
      for (const f of fs.readdirSync(dir)) {
        if (!f.endsWith(".json") || f.startsWith("_")) continue;
        try {
          const p = JSON.parse(fs.readFileSync(path.join(dir, f), "utf8"));
          // 文字列か文字列のリストで、どれか 1 つが一致すればよい。
          // hooks/dotagents-verify-gate.sh 側のコピーと同一に保つ。
          const pats = p?.match?.remote == null ? [] : [].concat(p.match.remote);
          if (pats.some((s) => typeof s === "string" && s !== "" && remote.includes(s))) { console.log(path.resolve(dir, f)); break; }
        } catch {}
      }
    } catch {}
  ' "$1" "$2" 2>/dev/null
}

cmd_profile() {
  local remote
  remote="$(git -C "${1:-.}" remote get-url origin 2>/dev/null)" || return 1
  matching_profile "$(profile_directory)" "$remote"
}

warn_if_no_profile() {
  local root="$1" remote profiles hit
  remote="$(git -C "$root" remote get-url origin 2>/dev/null || true)"
  profiles="$(profile_directory)"
  if [[ -z "$remote" ]]; then
    echo "  warning: git remote が無く、プロファイルを照合できない。ゲートは何も検査せずに通す。"
    return
  fi
  hit="$(matching_profile "$profiles" "$remote")"
  if [[ -n "$hit" ]]; then
    echo "  profile: ${hit##*/}"
  else
    echo
    echo "  WARNING: $remote に一致するプロファイルが無い"
    echo "  ゲートは有効になったが、実行するコマンドが無いので、毎ターン何も検査せずに通す。"
    echo "  検査させるには、先に $profiles/<name>.json を書くこと。/da-verify が手順を案内する。"
  fi
}

# ゲートがまた止められるよう、前の verdict を脇へ退けて示す。0 を返したら、呼び出し側が試行回数をリセットする。
report_prior_verdict() { # <dir holding VERDICT>
  local d="$1"
  [[ -f "$d/VERDICT" ]] || return 1
  mv -f "$d/VERDICT" "$d/VERDICT.prev" 2>/dev/null || return 1
  echo
  echo "  NOTE: 前回のゲートは、disarm ではなく、次の理由で終わっている:"
  printf '    reason  %s\n' "$(sed -n 2p "$d/VERDICT.prev" 2>/dev/null)"
  printf '    check   %s\n' "$(sed -n 3p "$d/VERDICT.prev" 2>/dev/null)"
  printf '    at      %s（%s 回試行後）\n' \
    "$(sed -n 1p "$d/VERDICT.prev" 2>/dev/null)" "$(sed -n 4p "$d/VERDICT.prev" 2>/dev/null)"
  echo "  その作業は検証されていない。完了扱いにする前に $d/VERDICT.prev を読むこと。"
  echo "  試行回数は 0 から数え直す。"
  return 0
}

# 旧版の wt/main には複数の作業ツリーの記録が混ざりうるので、現在の判定とは分けて示す。
legacy_unverified_dir() {
  [[ -n "$1" && -d "$1/wt/main" ]] && printf '%s' "$1/wt/main"
}

report_legacy_unverified() {
  local legacy
  if legacy="$(legacy_unverified_dir "$1")"; then
    printf '  未検証（どの作業ツリーの記録か分からない）: %s\n' "$legacy"
  fi
}

# 手動と違い、作業ツリーとセッションに限る。緑になれば外れることと、エージェントが実行できないチェックで
# 止めないことは、hook が AUTO を見て決める。
cmd_arm_auto() { # <session> [dir]
  local session="$1" root dir state base n=0 profile
  root="$(repo_root "${2:-}")"
  if dir="$(find_armed "$root")"; then
    [[ -e "$dir/AUTO" ]] || return 0   # 手動のゲートが既に見ている
    gate_touch_heartbeat "$dir"        # 編集中に、別のリポジトリのターン終了が期限切れにしないように
    grep -qxF -- "$session" "$dir/AUTO" && return 0
    printf '%s\n' "$session" >> "$dir/AUTO"
    # 前のセッションが諦めた記録は数え直す。同じセッションで数え直すと終われなくなる。
    state="$(state_dir_for "$dir" "$root")"
    report_prior_verdict "$state" >/dev/null && printf '{}\n' > "$state/attempts.json"
    return 0
  fi
  profile="$(cmd_profile "$root")"
  [[ -n "$profile" ]] || return 0
  # 自動で走らせるチェックが無ければ掛けない。条件は Stop hook の auto_only と同じ。
  node -e '
    const checks = require(process.argv[1]).checks || [];
    process.exit(checks.some((c) => c.gate && c.agent_may_run && c.auto === true) ? 0 : 1);
  ' "$profile" 2>/dev/null || return 0

  base="$GATE_DIR/$(slug_for "$root")"; dir="$base"
  while [[ "$(cat "$dir/ROOT" 2>/dev/null || cat "$dir/ACTIVE" 2>/dev/null || printf '%s' "$root")" != "$root" ]]; do
    n=$((n+1)); dir="$base-$n"
  done
  state="$(state_dir_for "$dir" "$root")"
  mkdir -p "$state" || die "$state を作れなかった"
  report_prior_verdict "$dir" >/dev/null; report_prior_verdict "$state" >/dev/null
  printf '{}\n' > "$state/attempts.json"
  : > "$state/delegated.json"
  printf '%s' "$root" > "$dir/ROOT"
  gate_now > "$dir/ARMED_AT"
  gate_touch_heartbeat "$dir"
  # 同じターンで commit しても、変更が HEAD に隠れないようにする。
  git -C "$root" rev-parse --verify --quiet HEAD > "$dir/BASE" || rm -f "$dir/BASE"
  # ACTIVE は最後。AUTO より先に見えると、手動のゲートとして全セッションを止める。
  printf '%s\n' "$session" >> "$dir/AUTO"
  printf '%s' "$root" > "$dir/ACTIVE" || die "$dir/ACTIVE を書き込めなかった"
  gate_trace "auto-arm" "$root" "編集を受けて、ゲートを自動で有効にした"
}

cmd_arm() {
  if [[ "${1:-}" == "--auto" ]]; then cmd_arm_auto "${2:--}" "${3:-}"; return; fi
  local root; root="$(repo_root "${1:-}")"
  local dir state
  if dir="$(find_armed "$root")"; then
    # メインのチェックアウトから継いだ場合もここに来るので、この作業ツリーのカウンタの置き場を用意する。
    state="$(state_dir_for "$dir" "$root")"
    mkdir -p "$state" 2>/dev/null || true
    gate_trace "gate.sh" "$root" "arm を要求されたが、ゲートは既に有効"
    echo "already armed: $dir"
    [[ -e "$dir/AUTO" ]] && { rm -f "$dir/AUTO"; echo "  自動のゲートを手動に切り替えた。/da-verify が無効にするまで、有効なまま残る"; }
    report_legacy_unverified "$dir"
    # 諦めたゲートが再び止められるよう、前の verdict を示して試行回数をやり直す。
    report_prior_verdict "$state" && printf '{}\n' > "$state/attempts.json"
    warn_if_no_profile "$root"
    return 0
  fi
  # basename が同じ別のリポジトリのゲートを乗っ取らないよう、空いている名前を探す。
  local base n=0
  base="$GATE_DIR/$(slug_for "$root")"
  if ! dir="$(find_ended "$root")" || [[ -f "$dir/ACTIVE" ]]; then
    dir="$base"
    while [[ -e "$dir/ACTIVE" ]] \
       || { [[ -e "$dir/ROOT" ]] && [[ "$(cat "$dir/ROOT" 2>/dev/null)" != "$root" ]]; }; do
      n=$((n+1))
      dir="$base-$n"
    done
  fi
  mkdir -p "$dir" || die "$dir を作れなかった"
  rm -f "$dir/AUTO" "$dir/BASE"
  printf '%s' "$root" > "$dir/ACTIVE" || die "$dir/ACTIVE を書き込めなかった"
  # ROOT は回収後も残し、`status` が前のゲートの持ち主を答えられるようにする。
  if [[ ! -s "$dir/ROOT" || ! -d "$dir/wt/main" ]]; then
    printf '%s' "$root" > "$dir/ROOT"
  fi
  gate_now > "$dir/ARMED_AT"
  gate_touch_heartbeat "$dir"
  state="$(state_dir_for "$dir" "$root")"
  mkdir -p "$state" || die "$state を作れなかった"
  printf '{}\n' > "$state/attempts.json"
  : > "$state/delegated.json"
  gate_trace "gate.sh" "$root" "armed"
  echo "armed: $dir"
  report_legacy_unverified "$dir"
  echo "  $(basename "$root") のゲートのチェックが失敗している間、ターンは終わらない"
  echo "  このリポジトリの worktree にも適用する。試行回数は worktree ごとに数える"
  echo "  ターンが 1 度も終わらないまま $(( $(gate_ttl_seconds) / 3600 ))h 経つと、ゲートは自動で無効になる"
  # 前の verdict は、期限切れなら番兵の隣、諦めたなら作業ツリーのカウンタの隣にある。
  report_prior_verdict "$dir"   || true
  report_prior_verdict "$state" || true
  warn_if_no_profile "$root"
}

cmd_disarm() {
  local root; root="$(repo_root "${1:-}")"
  local dir
  if ! dir="$(find_armed "$root")"; then
    echo "not armed"
    return 0
  fi
  # 旧 main の記録は消さない。linked worktree が削除されても辿れるよう、ROOT を主作業ツリーに書き換える。
  if [[ -d "$dir/wt/main" ]]; then
    local primary
    if IFS= read -r -d '' primary < <(git -C "$root" worktree list --porcelain -z) && [[ "$primary" == 'worktree '* ]]; then
      printf '%s' "${primary#worktree }" > "$dir/ROOT" || die "旧記録のリポジトリを保存できなかった"
    elif [[ ! -s "$dir/ROOT" ]]; then
      cp "$dir/ACTIVE" "$dir/ROOT" || die "旧記録のリポジトリを保存できなかった"
    fi
  fi
  rm -f "$dir/ACTIVE" "$dir/AUTO" "$dir/BASE" "$dir/ARMED_AT" "$dir/HEARTBEAT" "$dir/VERDICT" "$dir/VERDICT.prev"
  if [[ -d "$dir/wt/main" ]]; then
    (
      shopt -s dotglob nullglob
      for child in "$dir"/wt/*; do
        [[ "$child" -ef "$dir/wt/main" ]] || rm -rf -- "$child" || exit 1
      done
    ) || die "作業ツリーごとのゲートの記録を削除できなかった"
    report_legacy_unverified "$dir"
  else
    rm -rf "$dir/wt"
    rm -f "$dir/ROOT"
  fi
  rm -rf "$dir/primary" "$dir/linked"
  rm -f "$dir/attempts.json" "$dir/delegated.json"   # worktree 対応前の配置
  rmdir "$dir" 2>/dev/null || true
  gate_trace "gate.sh" "$root" "disarm でゲートを無効にした"
  echo "disarmed: $dir"
}

cmd_gc() {
  local f dir idle root ttl found=0
  ttl="$(gate_ttl_seconds)"
  shopt -s nullglob
  for f in "$GATE_DIR"/*/ACTIVE; do
    dir="$(dirname "$f")"
    idle="$(gate_idle_seconds "$dir")"
    if [[ -z "$idle" ]]; then
      # heartbeat が無ければ古いとみなさず、ここから数え始める。
      gate_touch_heartbeat "$dir"
      echo "clock started: $(cat "$f" 2>/dev/null)（heartbeat の記録が無かったので、いまから時間を測る）"
      found=1
      continue
    fi
    if (( idle > ttl )); then
      root="$(gate_expire "$dir" "$idle")"
      gate_log_verdict "${root:-$dir}" expired "アイドル $(( idle / 3600 ))h、gc が回収"
      echo "reclaimed: ${root:-$dir}（最後のターンから $(( idle / 3600 ))h、期限 $(( ttl / 3600 ))h）"
      found=1
    fi
  done
  (( found )) || echo "無効にするゲートは無い（最後のターンから $(( ttl / 3600 ))h を超えたゲートは無い）"
}

cmd_record() {
  local check="${1:-}"
  [[ -n "$check" ]] || die "記録するチェックの ID を指定すること: gate.sh record <check> [dir]"
  local root; root="$(repo_root "${2:-}")"
  local dir state
  dir="$(find_armed "$root")" || die "ゲートが有効でないので、記録する先が無い。
先に 'gate.sh arm' を実行するか、/da-verify に任せること。"
  # 委任の結果は、この作業ツリーだけの証拠。
  state="$(state_dir_for "$dir" "$root")"
  mkdir -p "$state" || die "$state を作れなかった"
  # hook は JSON として読まず、ID を grep する。
  printf '{"%s": "passed"}\n' "$check" >> "$state/delegated.json"
  gate_trace "gate.sh" "$root" "委任したチェックを記録した: $check"
  echo "recorded: $check"
}

# 機械向けの出力。`status` と同じく読み取りだけ。
cmd_status_json() {
  local root dir state ended
  root="$(repo_root "${1:-}")"
  dir="$(find_armed "$root" || true)"
  ended=""
  [[ -n "$dir" ]] || ended="$(find_ended "$root" || true)"
  state=""
  [[ -n "$dir" ]] && state="$(state_dir_for "$dir" "$root")"
  node -e '
    const fs = require("fs");
    const [root, dir, state, ended, idle, ttl, legacy] = process.argv.slice(1);
    const read = (p) => { try { return fs.readFileSync(p, "utf8") } catch { return "" } };
    const verdict = (p) => {
      const raw = read(p);
      if (!raw) return null;
      const l = raw.split("\n");
      return { at: l[0] ?? "", reason: l[1] ?? "", check: l[2] ?? "", attempts: Number(l[3]) || 0,
               exit: l[4] ?? "", agent: l[5] ?? "", command: l[6] ?? "" };
    };
    let attempts = {};
    try { attempts = JSON.parse(read(state + "/attempts.json") || "{}") } catch {}
    const recorded = read(state + "/delegated.json").split("\n").filter(Boolean)
      .map((l) => { try { return Object.keys(JSON.parse(l))[0] } catch { return null } }).filter(Boolean);
    const gaveUp = verdict(state + "/VERDICT");
    process.stdout.write(JSON.stringify({
      repo: root,
      armed: Boolean(dir),
      auto: Boolean(dir) && fs.existsSync(dir + "/AUTO"),
      dir: dir || null,
      state_dir: state || null,
      legacy_unverified: legacy || null,
      idle_seconds: idle === "" ? null : Number(idle),
      ttl_seconds: Number(ttl),
      gave_up: Boolean(gaveUp),
      verdict: gaveUp || verdict(ended + "/VERDICT"),
      attempts,
      recorded,
    }, null, 2) + "\n");
  ' "$root" "$dir" "$state" "$ended" "$( [[ -n "$dir" ]] && gate_idle_seconds "$dir" )" "$(gate_ttl_seconds)" "$(legacy_unverified_dir "${dir:-$ended}")"
}

cmd_status() {
  if [[ "${1:-}" == "--json" ]]; then cmd_status_json "${2:-}"; return 0; fi
  local root; root="$(repo_root "${1:-}")"
  local dir state deleg attempts ended
  if ! dir="$(find_armed "$root")"; then
    # 一度も掛けなかった場合と回収された場合を分けて示す。状態を読むだけで、回収はしない。
    if ended="$(find_ended "$root")" && [[ -f "$ended/VERDICT" ]]; then
      echo "not armed  ($root)"
      echo "  ended    $(sed -n 2p "$ended/VERDICT" 2>/dev/null) at $(sed -n 1p "$ended/VERDICT" 2>/dev/null)"
      [[ "$(sed -n 3p "$ended/VERDICT" 2>/dev/null)" == "-" ]] \
        || echo "  check    $(sed -n 3p "$ended/VERDICT" 2>/dev/null)"
      echo "  verdict  $ended/VERDICT"
      echo "  このゲートが止めていた作業は検証されていない。完了と言う前に verdict を読むこと。"
    else
      echo "not armed  ($root)"
    fi
    report_legacy_unverified "$ended"
    return 0
  fi
  state="$(state_dir_for "$dir" "$root")"
  report_legacy_unverified "$dir"
  echo "armed      $dir"
  [[ -e "$dir/AUTO" ]] && echo "  mode     自動（この作業ツリーを編集したセッションだけが対象。チェックが通れば無効になる）"
  echo "  repo     $root"
  echo "  idle     $(idle_hours "$dir")（$(( $(gate_ttl_seconds) / 3600 ))h を超えると自動で無効になる）"
  if [[ -f "$dir/VERDICT" ]]; then
    echo "  GAVE UP  $(sed -n 2p "$dir/VERDICT" 2>/dev/null)。$(sed -n 3p "$dir/VERDICT" 2>/dev/null) を $(sed -n 4p "$dir/VERDICT" 2>/dev/null) 回試して諦めた"
    echo "           このゲートはもう止めない。$dir/VERDICT を参照"
  fi
  [[ "$(cat "$dir/ACTIVE" 2>/dev/null)" == "$root" ]] \
    || echo "  inherited from $(cat "$dir/ACTIVE" 2>/dev/null)"
  # worktree 対応前の記録は番兵の隣にある。無視すると、委任したチェックを人にもう一度頼むことになる。
  deleg="$state/delegated.json"
  attempts="$state/attempts.json"
  if [[ "$(cat "$dir/ACTIVE" 2>/dev/null)" == "$root" ]]; then
    [[ -e "$deleg" ]] || deleg="$dir/delegated.json"
    [[ -e "$attempts" ]] || attempts="$dir/attempts.json"
  fi
  if [[ -s "$deleg" ]]; then
    echo "  recorded $(tr '\n' ' ' < "$deleg")"
  else
    echo "  recorded （まだ無い）"
  fi
  if [[ -s "$attempts" ]] && ! grep -qx '{}' "$attempts"; then
    echo "  attempts $(tr -d '\n ' < "$attempts")"
  fi
}

# チェックの実装を 1 つに保つため、Stop hook を dry で動かす。番兵は要らず、試行回数も verdict も変えない。
cmd_verify() {
  local as_json=0
  [[ "${1:-}" == "--json" ]] && { as_json=1; shift; }
  local root; root="$(repo_root "${1:-}")"

  # インストール済みのコピーは古いことがあるので、このリポジトリの hook を使う。
  local hook; hook="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/hooks/dotagents-verify-gate.sh"
  [[ -f "$hook" ]] || die "このスクリプトの隣に hooks/dotagents-verify-gate.sh が見つからない"

  local out err report rc=0
  out="$(mktemp "${TMPDIR:-/tmp}/dotagents-verify.XXXXXX")" || die "mktemp に失敗した"
  err="$(mktemp "${TMPDIR:-/tmp}/dotagents-verify.XXXXXX")" || die "mktemp に失敗した"
  report="$(mktemp "${TMPDIR:-/tmp}/dotagents-verify.XXXXXX")" || die "mktemp に失敗した"
  # shellcheck disable=SC2064
  trap "rm -f '$out' '$err' '$report'" EXIT

  printf '{"cwd":"%s","hook_event_name":"Stop"}' "$root" \
    | DOTAGENTS_GATE_DRY=1 DOTAGENTS_GATE_REPORT="$report" bash "$hook" >"$out" 2>"$err" || rc=$?

  if (( as_json )); then
    node -e '
      const fs = require("fs");
      const [outP, errP, rc, root, reportP] = process.argv.slice(1);
      const read = (p) => { try { return fs.readFileSync(p, "utf8") } catch { return "" } };
      const detail = (read(outP) + read(errP)).trim();
      // 失敗の報告では、hook が 1 行目に "gate: <check id>" を出す。
      const m = detail.match(/^gate:\s*(\S+)/m);
      const id = m && m[1] !== "all" && m[1] !== "nothing" ? m[1] : null;
      const kind = (detail.match(/^\s*kind\s*:\s*(\S+)/m) || [])[1] ?? null;

      // 散文に任せていた事実はサイドカーが運ぶ。無い・読めない時は閉じる側に倒す。
      // `checked: null` と `ok: false` にし、「実行したとみなす」ことはしない。
      // `verify` は意図してリポジトリ内の hook を動かすので、版のずれに配慮する場面は無い。
      let rep = null;
      try { rep = JSON.parse(read(reportP)) } catch {}
      const sane = rep && typeof rep === "object" && Number.isInteger(rep.ran);
      let ok = rc === "0";
      if (!sane) ok = false;

      process.stdout.write(JSON.stringify({
        repo: root, ok, exit: Number(rc), check: id, kind, detail,
        profile: sane ? (rep.profile ?? null) : null,
        changed_files: sane ? (rep.changed_files ?? null) : null,
        ran: sane ? rep.ran : null,
        checked: sane ? rep.ran > 0 : null,
        skipped: sane ? (rep.skipped ?? []) : null,
        passed: sane ? (rep.passed ?? []) : null,
      }, null, 2) + "\n");
    ' "$out" "$err" "$rc" "$root" "$report"
  else
    cat "$out"
    cat "$err" >&2
  fi
  return "$rc"
}

# 冒頭の `#   gate.sh ` で始まる行を usage として出す。行番号で拾うと、追記した時に漏れる。
usage() { grep -E '^#   gate\.sh ' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit "${1:-0}"; }

[[ $# -gt 0 ]] || usage 1
cmd="$1"; shift
case "$cmd" in
  arm)       cmd_arm    "$@" ;;
  disarm)    cmd_disarm "${1:-}" ;;
  record)    cmd_record "${1:-}" "${2:-}" ;;
  status)    cmd_status "${1:-}" "${2:-}" ;;
  profile)   cmd_profile "${1:-}" ;;
  gc)        cmd_gc ;;
  verify)    cmd_verify "${1:-}" "${2:-}" ;;
  -h|--help) usage ;;
  *) die "不明なコマンド: $cmd" ;;
esac
