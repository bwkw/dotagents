#!/usr/bin/env bash
# このリポジトリの全スキルを lint する。
#
#   verify-skills.sh [path ...]     既定は <repo>/skills
#
# エラーがあれば非 0 で終わる。警告では失敗しない。検査は AGENTS.md の不変条件に対応する。

set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOTS=("$@")
[[ ${#ROOTS[@]} -eq 0 ]] && ROOTS=("$REPO/skills")

# 本文はセッションの間コンテキストに残り、自動圧縮の後は先頭の約 5,000 トークンしか戻らない。
MAX_BYTES=12288
MAX_LINES=500
# 説明文は全部が常にコンテキストに入るので、合計も抑える。
MAX_DESC_TOTAL=8000
MAX_DESC_ONE=500

errors=0
warnings=0
desc_total=0
count=0

c_red=$'\033[31m'; c_yellow=$'\033[33m'; c_green=$'\033[32m'; c_dim=$'\033[2m'; c_off=$'\033[0m'
err()  { printf '%s✗%s %s: %s\n' "$c_red" "$c_off" "$1" "$2"; errors=$((errors+1)); }
warn() { printf '%s!%s %s: %s\n' "$c_yellow" "$c_off" "$1" "$2"; warnings=$((warnings+1)); }

# node_modules と .venv は指示の配布物ではないので、どの走査でも除く。
instruction_files() {
  local root="$1"; shift
  find "$root" \( -type d \( -name node_modules -o -name .venv \) -prune \) \
    -o \( "$@" \) -print 2>/dev/null
}

frontmatter_value() {
  awk -v key="$2" '
    NR==1 && $0=="---" { inside=1; next }
    inside && $0=="---" { exit }
    inside {
      k=$0; sub(/:.*/,"",k); gsub(/^[ \t]+|[ \t]+$/,"",k)
      if (k==key) { v=$0; sub(/^[^:]*:[ \t]*/,"",v); print v; exit }
    }
  ' "$1"
}

has_frontmatter_key() {
  awk -v key="$2" '
    NR==1 && $0=="---" { inside=1; next }
    inside && $0=="---" { exit }
    inside {
      k=$0; sub(/:.*/,"",k); gsub(/^[ \t]+|[ \t]+$/,"",k)
      if (k==key) { found=1; exit }
    }
    END { exit !found }
  ' "$1"
}

# 下の検査は frontmatter を緩く読むので、本物の YAML パーサーが弾く形を先に見る。パーサーそのものは CI が通す。
frontmatter_problem() {
  awk 'NR==1&&$0=="---"{i=1;next} i&&$0=="---"{exit} i' "$1" | node -e '
    let raw = "";
    process.stdin.on("data", (d) => (raw += d));
    process.stdin.on("end", () => {
      for (const [n, line] of raw.split("\n").entries()) {
        if (!line.trim() || /^\s*#/.test(line)) continue;
        if (/^\s+/.test(line)) continue;                       // 継続行か入れ子のブロック
        const m = line.match(/^([A-Za-z0-9_-]+)\s*:\s?(.*)$/);
        if (!m) { console.log(`${n + 1} 行目: key: value の組ではない -- ${line.trim().slice(0, 60)}`); return; }
        const v = m[2];
        if (v === "" || /^["'"'"'[{>|]/.test(v)) continue;      // 引用・フロー・ブロックスカラー
        // プレーンスカラーは ": " を含めない。YAML が入れ子のマッピングと読んでエラーになる。
        if (/:\s/.test(v)) {
          console.log(`${n + 1} 行目: '"'"'${m[1]}'"'"' が引用なしで ": " を含む -- YAML は入れ子のマッピングと読む。値を引用するか、em ダッシュを使う。`);
          return;
        }
        if (/^[@`*&!%]/.test(v)) {
          console.log(`${n + 1} 行目: '"'"'${m[1]}'"'"' が YAML の指示子文字で始まる -- 引用する。`);
          return;
        }
        if (/\t/.test(line)) { console.log(`${n + 1} 行目: タブ文字 -- YAML はインデントにタブを禁じている。`); return; }
      }
    });
  ' 2>/dev/null
}

check_skill() {
  local dir="$1"
  local name; name="$(basename "$dir")"
  local skill="$dir/SKILL.md"
  local id="skills/$name"

  [[ -f "$skill" ]] || { err "$id" "SKILL.md が無い"; return; }
  count=$((count+1))

  head -1 "$skill" | grep -qx -- '---' || { err "$id" "SKILL.md が YAML frontmatter で始まっていない"; return; }

  local yaml_problem; yaml_problem="$(frontmatter_problem "$skill")"
  if [[ -n "$yaml_problem" ]]; then
    err "$id" "frontmatter が不正 -- $yaml_problem"
    return
  fi

  local fm_name desc
  fm_name="$(frontmatter_value "$skill" name)"
  desc="$(frontmatter_value "$skill" description)"

  [[ -n "$fm_name" ]] || err "$id" "frontmatter に 'name' が無い"
  [[ -n "$desc"    ]] || err "$id" "frontmatter に 'description' が無い"

  # `model:` は利用者が選んだモデルを黙って切り替えるので禁じる（不変条件 10）。
  if has_frontmatter_key "$skill" model; then
    smodel="$(frontmatter_value "$skill" model)"
    [[ "$smodel" == "inherit" ]] \
      || err "$id" "frontmatter が 'model: $smodel' を固定している -- スキルは利用者が選んだモデルを切り替えてはならない。フィールドを削除する"
  fi

  # 呼び出し名はディレクトリ名で決まる。
  if [[ -n "$fm_name" && "$fm_name" != "$name" ]]; then
    warn "$id" "frontmatter の name '$fm_name' がディレクトリ名 '$name' と違う（呼び出しは /${name}）"
  fi

  local dlen=${#desc}
  desc_total=$((desc_total + dlen))
  if (( dlen > MAX_DESC_ONE )); then
    warn "$id" "説明文が ${dlen} 文字（目標は ${MAX_DESC_ONE} 以下）"
  fi
  # 自動呼び出しは、説明文と依頼の照合に依存する。
  # dotagents:when-clause-tokens use (this|it|when)|when |after |before |時|する場合
  # hooks/dotagents-lint-skill-frontmatter.sh の一覧と同一に保つ（下で検査する）。
  if ! grep -qiE 'use (this|it|when)|when |after |before |時|する場合' <<<"$desc"; then
    warn "$id" "説明文にいつ使うかの句が無い -- 自動呼び出しが当てにならない"
  fi

  local bytes lines
  bytes=$(wc -c <"$skill" | tr -d ' ')
  lines=$(wc -l <"$skill" | tr -d ' ')
  if (( bytes > MAX_BYTES )); then
    if [[ "$dir" == "$REPO/skills/"* ]]; then
      err "$id" "SKILL.md が ${bytes} バイト（上限 ${MAX_BYTES}）-- 詳細を reference/ へ移す"
    else
      warn "$id" "SKILL.md が ${bytes} バイト（上限 ${MAX_BYTES}）-- 呼ぶとその分がセッション中ずっとコンテキストに居座る。削除を検討する"
    fi
  fi
  (( lines > MAX_LINES )) && warn "$id" "SKILL.md が ${lines} 行（目標は ${MAX_LINES} 以下）"

  # 不変条件 2。名前で呼ばれるスキルに付けると、呼び出しが黙って塞がる。
  local DMI_GATE="da-verify"                                                  # dotagents:dmi-gate
  local DMI_DISPATCH="x-review-backend x-review-frontend x-review-infra x-present" # dotagents:dmi-dispatch
  if has_frontmatter_key "$skill" disable-model-invocation; then
    if [[ " $DMI_GATE " == *" $name "* ]]; then
      err "$id" "'disable-model-invocation' を付けてはならない -- 'gate.sh arm' を実行するのはこれだけで、付けると Stop ゲートが arm されず毎ターン素通りする（開いたまま失敗する）"
    elif [[ "$name" == "x-present" && " $DMI_DISPATCH " == *" $name "* ]]; then
      err "$id" "da-adr が ADR 図の生成を依頼する先 -- disable-model-invocation を外す"
    elif [[ " $DMI_DISPATCH " == *" $name "* ]]; then
      err "$id" "da-review が名前で呼ぶ先 -- 'disable-model-invocation' はプログラムからの Skill 呼び出しとサブエージェントの事前読み込みも塞ぐので、da-review はこの層をレビュー済みと報告しつつ何もレビューしなくなる"
    fi
    # それ以外のスキルに付けるのは正しい。
  fi

  # 不変条件 1。Cursor は Claude 専用の frontmatter を無視するので、同じ制約を本文にも求める。
  local body; body="$(awk 'NR==1&&$0=="---"{i=1;next} i&&$0=="---"{i=0;next} !i' "$skill")"

  if has_frontmatter_key "$skill" allowed-tools; then
    # 活用形（"never modifies" など）にも当てる。
    if grep -qiE 'never (modif|writ|edit|chang|touch)|read-only|does not (modify|write|touch)|only reports|読み取り専用|変更しない|書き換えない|触らない|報告だけ' <<<"$body"; then
      :
    elif [[ "$dir" == "$REPO/skills/"* ]]; then
      err "$id" "'allowed-tools' を宣言しているが本文が制約を書いていない -- Cursor では強制されない（docs/decisions.md を参照）"
    else
      warn "$id" "'allowed-tools' を宣言しているが本文が制約を書いていない -- その制約は Cursor には存在しない"
    fi
  fi

  # 本文がサブエージェントを使うなら、allowed-tools にも Task が要る。
  if has_frontmatter_key "$skill" allowed-tools \
     && grep -qiE 'parallel subagents|dispatch (them|the)|Task tool|launch .*subagent|サブエージェントを(並列|起動|立ち上げ)' <<<"$body" \
     && ! grep -qE '^allowed-tools:.*\bTask\b' <<<"$(frontmatter_value "$skill" allowed-tools | sed 's/^/allowed-tools: /')"; then
    err "$id" "本文はサブエージェントに振るのに 'allowed-tools' に Task が無い -- 書いてあることをスキルが実行できない"
  fi

  if has_frontmatter_key "$skill" context; then
    grep -qiE 'subagent|sub-agent|Task tool|separate context|fresh context|サブエージェント|別のコンテキスト' <<<"$body" \
      || err "$id" "'context:' を宣言しているが本文がサブエージェントで実行するよう書いていない -- Cursor では無視される（docs/decisions.md を参照）"
  fi

  # 不変条件 8。自作だけを見る。インストール先にある他人のスキルには印が無い。
  if [[ "$dir" == "$REPO/skills/"* ]]; then
    local fm_block; fm_block="$(awk 'NR==1&&$0=="---"{i=1;next} i&&$0=="---"{exit} i' "$skill")"
    grep -q 'source: bwkw/dotagents' <<<"$fm_block" \
      || err "$id" "frontmatter に 'metadata.source: bwkw/dotagents' が無い -- 自作はインストール済みのサードパーティのスキルと見分けられなければならない"
  fi

  # 題と節の順。スキルごとに形が違うと、止まる条件や完了条件を探す場所が毎回変わる。知らない名前の節は間に置ける。
  if [[ "$dir" == "$REPO/skills/"* ]]; then
    local shape
    while IFS= read -r shape; do
      [[ -z "$shape" ]] || err "$id" "$shape"
    done < <(node -e '
      const [name, body] = process.argv.slice(1);
      const order = ["実行条件", "ワークフロー上の位置", "読むファイル", "手順", "根拠の扱い", "出力", "完了条件", "次に"];
      const lines = body.replace(/^```[\s\S]*?^```/gm, "").split("\n");
      const title = lines.find((l) => l.startsWith("# ")) ?? "";
      if (!title.startsWith(`# /${name} — `)) console.log(`題が「# /${name} — 役割」の形でない: ${title || "無し"}`);
      const heads = lines.filter((l) => l.startsWith("## ")).map((l) => l.slice(3).trim());
      const known = heads.filter((h) => order.includes(h));
      const want = [...known].sort((a, b) => order.indexOf(a) - order.indexOf(b));
      if (known.join() !== want.join()) console.log(`節の順が違う: ${known.join("、")} -- ${want.join("、")} の順にする`);
      const need = name.startsWith("da-") ? ["実行条件", "読むファイル", "完了条件"] : [];
      const missing = need.filter((h) => !heads.includes(h));
      if (missing.length) console.log(`da-* に要る節が無い: ${missing.join("、")}`);
    ' "$name" "$body")
  fi

  # reference/ は指示に従って読まれる。リポジトリの外を指すリンクは、認証情報などを読ませうる。
  local link target
  while IFS= read -r link; do
    [[ -n "$link" ]] || continue
    if [[ ! -e "$link" ]]; then
      err "$id" "リンク先の無いシンボリックリンク: ${link#"$dir"/} -> $(readlink "$link")"
      continue
    fi
    target="$(cd "$(dirname "$link")" && cd "$(dirname "$(readlink "$link")")" 2>/dev/null && pwd)"
    if [[ -n "$target" && "$target" != "$REPO"/* && "$target" != "$REPO" ]]; then
      err "$id" "シンボリックリンクがリポジトリの外を指す: ${link#"$dir"/} -> $target"
    fi
  done < <(instruction_files "$dir" -type l)

  # 相対パスは、cwd の違うサブエージェントで解決しない。
  if [[ -d "$dir/reference" ]]; then
    # 本文に CLAUDE_SKILL_DIR があるかではなく、パスを 1 つずつ見る。
    local bare
    bare="$(grep -oE '(^|[^/${])reference/[a-z0-9_-]+\.md' <<<"$body" | sed 's/^[^r]*//' | sort -u | tr '\n' ' ')"
    if [[ -n "${bare// /}" ]]; then
      err "$id" "reference ファイルを相対パスで指している（${bare% }）-- サブエージェントの cwd はこちらと違うので、\${CLAUDE_SKILL_DIR}/reference/... を使う"
    fi

    # 別の reference を経由する資料も辿る。孤立した資料同士の循環は到達扱いにしない。
    local ref orphan
    while IFS= read -r orphan; do
      [[ -z "$orphan" ]] || warn "$id" "reference/$orphan に SKILL.md から辿り着けない"
    done < <(node -e '
      const fs = require("node:fs"), path = require("node:path");
      const [dir, repo] = process.argv.slice(1);
      const root = path.join(dir, "reference"), remaining = new Set();
      for (const name of fs.readdirSync(root)) {
        if (fs.statSync(path.join(root, name), {throwIfNoEntry: false})?.isFile()) remaining.add(name);
      }
      const queue = [fs.readFileSync(path.join(dir, "SKILL.md"), "utf8").replace(/^---[\s\S]*?\n---\r?\n/, "")];
      while (queue.length) {
        const content = queue.pop();
        for (const name of remaining) {
          if (!content.includes(name)) continue;
          remaining.delete(name);
          const file = path.join(root, name);
          if (!name.endsWith(".md")) continue;
          if (fs.lstatSync(file).isSymbolicLink() && !fs.realpathSync(file).startsWith(repo + path.sep)) continue;
          queue.push(fs.readFileSync(file, "utf8"));
        }
      }
      for (const name of remaining) console.log(name);
    ' "$dir" "$REPO")

    # 名指しているのに無いファイルも見る。
    local mentioned
    for mentioned in $(grep -oE 'reference/[a-z0-9_-]+\.md' <<<"$body" | sed 's|^reference/||' | sort -u); do
      [[ -e "$dir/reference/$mentioned" ]] \
        || err "$id" "reference/$mentioned を名指しているが、そのファイルが無い -- この指示に従っても開くものが無い"
    done

    # reference から兄弟ファイルへの参照も見る。_shared/ へのリンクは、スキルごとに置く兄弟が違うので対象にしない。
    local sibling
    for ref in "$dir"/reference/*.md; do
      [[ -f "$ref" && ! -L "$ref" ]] || continue
      for sibling in $(grep -oE '`(\$\{CLAUDE_SKILL_DIR\}/reference/)?[a-z0-9_-]+\.md`' "$ref" | tr -d '`' | sed 's@.*/@@' | sort -u); do
        [[ -e "$dir/reference/$sibling" ]] \
          || err "$id" "reference/$(basename "$ref") が $sibling を名指しているが、このスキルの reference/ に無い -- 書き直しの代わりに置いた 1 行の参照の先が空"
      done
    done
  fi

  # 名前で呼ばれないスキルに付けると、打てず、説明文の照合でしか見つからない。
  if has_frontmatter_key "$skill" user-invocable; then
    local ui
    ui="$(awk 'NR==1&&$0=="---"{i=1;next} i&&$0=="---"{exit} i' "$skill" \
          | sed -n 's/^user-invocable:[[:space:]]*//p' | tr -d '"'"'"' ')"
    if [[ "$ui" == "false" ]]; then
      if [[ " $DMI_DISPATCH " != *" $name "* ]]; then
        err "$id" "'user-invocable: false' を付けているが、これを呼ぶものが無い -- 呼び出し先一覧に足すか、フィールドを削除する"
      fi
      has_frontmatter_key "$skill" disable-model-invocation \
        && err "$id" "'user-invocable: false' と 'disable-model-invocation' を両方付けている -- 前者は打つのを、後者はモデルを塞ぎ、スキルはどの経路からも届かない"
    fi
  fi

  grep -qiE '^##+ .*(precondition|実行条件)' <<<"$body" \
    || warn "$id" "実行条件の節が無い -- 不正な入力で綺麗に止まれない"
}

echo "スキルを lint する"
echo
for root in "${ROOTS[@]}"; do
  [[ -d "$root" ]] || { err "$root" "ディレクトリではない"; continue; }
  for dir in "$root"/*/; do
    [[ -d "$dir" ]] || continue
    [[ "$(basename "$dir")" == _* ]] && continue   # _shared ほか _ で始まる補助ディレクトリ（_template はここではなくリポジトリ直下）
    check_skill "${dir%/}"
  done
done

# 保護対象の名前は 2 ファイルに書いてある。片方だけ改名すると、何も守らないまま検査が通る。
if [[ -d "$REPO/skills" ]]; then
  echo
  echo "disable-model-invocation の範囲を検査する"
  hook_file="$REPO/hooks/dotagents-lint-skill-frontmatter.sh"

  # マーカー付きの行から名前を読む。マーカー自体をスキル名と誤読しないよう先に剥がす。`#` は bash、`//` は hook の JS。
  # $0 は source された時に呼び出し元になるので、BASH_SOURCE を使う。
  marked_names() { # <file> <marker>
    grep -E "dotagents:$2([^-a-z0-9]|$)" "$1" 2>/dev/null \
      | sed 's|[#/]*[[:space:]]*dotagents:.*$||' \
      | grep -oE '[a-z][a-z0-9]*(-[a-z0-9]+)+' | sort -u
  }
  linter_names="$( { marked_names "${BASH_SOURCE[0]}" dmi-gate; marked_names "${BASH_SOURCE[0]}" dmi-dispatch; } | sort -u)"
  hook_names="$(   { marked_names "$hook_file"        dmi-gate; marked_names "$hook_file"        dmi-dispatch; } | sort -u)"

  scope_ok=1
  if [[ -z "$linter_names" ]]; then
    err "scope" "'dotagents:dmi-gate'/'dotagents:dmi-dispatch' の宣言が verify-skills.sh に無い -- 2 つの一覧を比べられるのはこのマーカーのおかげで、消すと検査も消える"
    scope_ok=0
  fi
  if [[ -z "$hook_names" ]]; then
    err "scope" "'dotagents:dmi-gate'/'dotagents:dmi-dispatch' の宣言が lint フックに無い -- 2 つの一覧を比べられるのはこのマーカーのおかげで、消すと検査も消える"
    scope_ok=0
  fi
  while read -r pn; do
    [[ -n "$pn" ]] || continue
    [[ -f "$REPO/skills/$pn/SKILL.md" ]] \
      || { err "scope" "'$pn' は disable-model-invocation から保護されているが skills/$pn が無い -- リネームで一覧が追従しておらず、ガードレールは何も守っていない"; scope_ok=0; }
  done <<<"$linter_names"

  if [[ -n "$hook_names" && -n "$linter_names" ]] && [[ "$linter_names" != "$hook_names" ]]; then
    err "scope" "verify-skills.sh と lint フックが保護する名前が違う -- 両方が一致しないと、片方が黙って強制をやめる"
    printf '%s  linter: %s%s\n' "$c_dim" "$(tr '\n' ' ' <<<"$linter_names")" "$c_off"
    printf '%s  hook:   %s%s\n' "$c_dim" "$(tr '\n' ' ' <<<"$hook_names")" "$c_off"
    scope_ok=0
  fi

  (( scope_ok )) && printf '%s✓%s 保護対象の名前は実在し、2 つの強制箇所が一致: %s\n' \
    "$c_green" "$c_off" "$(tr '\n' ' ' <<<"$linter_names")"
fi

# 2 つの写しがずれると、片方が掛けたゲートをもう片方が見つけられない。
gate_sh="$REPO/scripts/gate.sh"
gate_hook="$REPO/hooks/dotagents-verify-gate.sh"
if [[ -f "$gate_sh" && -f "$gate_hook" ]]; then
  echo
  echo "共有のゲートブロックを検査する"
  extract_identity() {
    sed -n '/^# >>> dotagents:gate-shared/,/^# <<< dotagents:gate-shared/p' "$1"
  }
  ident_a="$(extract_identity "$gate_sh")"
  ident_b="$(extract_identity "$gate_hook")"
  if [[ -z "$ident_a" ]]; then
    err "gate-shared" "scripts/gate.sh に '# >>> dotagents:gate-shared' ブロックが無い -- 複製を検査できるのはこのマーカーのおかげで、消すと検査も消える"
  elif [[ -z "$ident_b" ]]; then
    err "gate-shared" "hooks/dotagents-verify-gate.sh に '# >>> dotagents:gate-shared' ブロックが無い -- 複製を検査できるのはこのマーカーのおかげで、消すと検査も消える"
  elif [[ "$ident_a" != "$ident_b" ]]; then
    err "gate-shared" "2 つの写しがずれている -- gate.sh がリポジトリや作業ツリーをフックと違うように解決し、片方が arm したディレクトリをもう片方が強制しなくなる"
    printf '%s  最初の差分:%s\n' "$c_dim" "$c_off"
    diff <(printf '%s\n' "$ident_a") <(printf '%s\n' "$ident_b") | head -8 | sed "s/^/$(printf '%s' "$c_dim")    /"
    printf '%s%s\n' "$c_off" ""
  else
    printf '%s✓%s 共有のゲートブロックは gate.sh とフックでバイト単位で一致（%s 行）\n' \
      "$c_green" "$c_off" "$(printf '%s\n' "$ident_a" | wc -l | tr -d ' ')"
  fi
fi

# 作業をどの変更に分けて出すかは、da-review の着地計画でしか決めない。
dr="$REPO/skills/da-review/reference/design.md"
if [[ ! -f "$dr" ]]; then
  err "landing-plan" "da-review の設計経路が無い"
else
  echo
  echo "設計レビューの着地計画を検査する"
  if ! grep -q 'Landing plan' "$dr"; then
    err "landing-plan" "skills/da-review が 'Landing plan' 節を出さなくなった -- 作業をどの変更に分けて出すかを決めるものがツールキットにほかに無い"
  elif ! grep -q 'What gates it' "$dr"; then
    err "landing-plan" "着地計画の表から 'What gates it' 列が消えた -- ゲートを名指せない着地は検証できず、この列が表をただの一覧以上のものにしている"
  else
    printf '%s✓%s 設計レビューは着地ごとのゲート付きで着地計画を出す\n' "$c_green" "$c_off"
  fi
fi

# レビューのコストを決める規則。分担を決める da-review の本文と、層のスキルが従う手順の両方に、両方の段があることを見る。
echo
echo "レビューの実行形態（inline / fan-out）の規則が本文に書かれているか検査する"
budget_missing=""
for bf in "$REPO/skills/_shared/review-process.md" "$REPO/skills/da-review/SKILL.md"; do
  bs="${bf#"$REPO/skills/"}"
  [[ -f "$bf" ]] || { budget_missing="$budget_missing $bs(absent)"; continue; }
  bbody="$(awk 'NR==1&&$0=="---"{i=1;next} i&&$0=="---"{i=0;next} !i' "$bf")"
  grep -qiE 'inline, no subagents' <<<"$bbody" && grep -qiE 'fan-out' <<<"$bbody" \
    || budget_missing="$budget_missing $bs"
done
# fan-out を決めるのは da-review だけなので、閾値と反証役の名前も見る。
drb="$(awk 'NR==1&&$0=="---"{i=1;next} i&&$0=="---"{i=0;next} !i' "$REPO/skills/da-review/SKILL.md" 2>/dev/null)"
grep -qE '1,000 行' <<<"$drb" && grep -qE 'x-review-verifier' <<<"$drb" \
  || budget_missing="$budget_missing da-review(閾値か反証役)"
if [[ -n "$budget_missing" ]]; then
  err "review-execution-rule" "レビューの実行形態の規則が次の本文に無い:$budget_missing -- 層のスキルが自分でサブエージェントを起動し、費用が膨らむ"
else
  printf '%s✓%s inline の段と fan-out の段が、分担を決める本文と、層の手順の両方にある\n' "$c_green" "$c_off"
fi

# 3 観点で見る所見の上限は、規則と記録の両方にマーカーで書く。過去を記録する行にはマーカーを置かない。
echo
echo "3 観点の上限が規則と記録で一致しているか検査する"
lens_caps="$(grep -rhoE 'dotagents:lens-cap [0-9]+' \
  "$REPO/skills/_shared/review-verification.md" "$REPO/docs/decisions.md" 2>/dev/null | grep -oE '[0-9]+')"
lens_n="$(printf '%s\n' "$lens_caps" | grep -c .)"
lens_uniq="$(printf '%s\n' "$lens_caps" | sort -u | grep -c .)"
if (( lens_n < 2 )); then
  err "lens-cap" "3 観点の上限に付いた 'dotagents:lens-cap <n>' マーカーが 2 つ未満 -- skills/_shared/review-verification.md（規則）と docs/decisions.md（記録）の両方に書く。でないと次の変更がまた記録されない"
elif (( lens_uniq != 1 )); then
  err "lens-cap" "3 観点の上限が規則と記録で食い違う（$(printf '%s ' $lens_caps)）-- docs/decisions.md がスキルの実際にしないレビューを説明することになる"
else
  printf '%s✓%s 3 観点の上限は規則と記録の両方で %s\n' "$c_green" "$c_off" "$(printf '%s\n' "$lens_caps" | head -1)"
fi

# 6a が受け付けない重大度を並べ方の規則が名指すと、モデルは範囲を広げるか規則を捨てる。
echo
echo "反証パスが除外した所見を並べさせていないか検査する"
# アンカーの文が無い時は、飛ばさずエラーにする。条件に使うと、言い換えただけで検査が黙って無効になる。
vf="$REPO/skills/_shared/review-verification.md"
if [[ -f "$vf" ]]; then
  if ! grep -q '対象は `severity=critical` の所見と `irreversible=true` の所見だけ' "$vf"; then
    err "verify-scope" "skills/_shared/review-verification.md が、この検査のアンカーの形で 6a の範囲を書かなくなった -- ファイルと一緒に検査も言い換える。でないとアンカーが見つからないことで検査が通る"
  else
    # 「重大度の順」は後ろの節にも出るので、6a の節だけを見る。
    sect="$(awk '/^## 6a\./{i=1} /^## 6b\./{i=0} i' "$vf")"
    if grep -A1 '重大度の順' <<<"$sect" | grep -qE '💡|🟡'; then
      err "verify-scope" "6a は critical/irreversible しか受けないのに、並べ方の規則が 💡/🟡 を名指す -- 取るなと言った所見を並べろと言っている"
    else
      printf '%s✓%s 反証パスは受け付ける重大度だけを並べる\n' "$c_green" "$c_off"
    fi
  fi
fi

# 到達性を示せず低く置いた所見は、どこかで確定させる必要がある。6a は下げるだけ、6b は上げ下げの両方で確定させる。
echo
echo "暫定の重大度を確定させるパスがあるか検査する"
vf="$REPO/skills/_shared/review-verification.md"
if [[ -f "$vf" ]]; then
  sd_markers="$(grep -c 'dotagents:severity-direction' "$vf" || true)"
  if ! grep -q 'dotagents:severity-direction 6a-lowers-only' "$vf" \
    || ! grep -q 'dotagents:severity-direction 6b-settles' "$vf"; then
    err "severity-direction" "skills/_shared/review-verification.md に 'dotagents:severity-direction' マーカーが足りない（${sd_markers} 個。6a-lowers-only と 6b-settles が要る）-- マーカーが検査そのもので、消すとどのパスが重大度を上げてよいかの守りが消える"
  else
    a6="$(awk '/^## 6a\./{i=1} /^## 6b\./{i=0} i' "$vf")"
    b6="$(awk '/^## 6b\./{i=1;print;next} /^## /{i=0} i' "$vf")"
    if ! grep -q '下げることしかできない' <<<"$a6"; then
      err "severity-direction" "6a が、重大度の観点は下げることしかできないと書かなくなった -- ファイルと一緒に検査も言い換える。でないとアンカーが見つからないことで検査が通る"
    elif ! grep -q '暫定の重大度を確定させる' <<<"$b6"; then
      err "severity-direction" "6b が暫定の重大度を確定させる役目を失った -- 到達性の裏付けが無くて低く置いた所見を仕上げるパスが無くなり、仮置きが判定として出荷される"
    elif ! grep -q 'ここでは引き上げてよい' <<<"$b6"; then
      err "severity-direction" "6b は確定を書くが引き上げを許さなくなった -- 下げるだけの確定では、偽陰性の側の穴が開いたまま"
    elif grep -qE '引き上げてよい|引き上げられる' <<<"$a6"; then
      err "severity-direction" "6a が重大度の引き上げを許している -- 反証パスの中での引き上げは同じファイルが禁じている。暫定の重大度は 6b で確定させる"
    else
      printf '%s✓%s 6a は下げるだけで、6b が暫定の重大度を確定させる\n' "$c_green" "$c_off"
    fi
  fi
fi

# 発見フェーズが順位で捨てた所見は、どこにも数えられない。上限は、溢れを開示する報告側だけに置く。
echo
echo "発見フェーズに開示されない順位の上限が無いか検査する"
fd="$REPO/skills/_shared/review-findings.md"
if [[ -f "$fd" ]]; then
  # 上限の書き方は 1 つではないので、言い回しを並べる。
  if grep -qiE '(top|highest|first|best) [0-9]+ per cluster|cap [^.]{0,30} (at|to) [0-9]+ per cluster|[0-9]+ per cluster by severity|クラスタ(ごと|あたり)[^。]{0,20}(上位|最大|先頭) ?[0-9]+' "$fd"; then
    err "find-rank-cap" "発見フェーズがまた順位で所見を絞っている -- 順位の上限が捨てたものは誰も数えない。review-report.md の出力予算を使えば、溢れは読み手に見える注記に畳まれる"
  else
    printf '%s✓%s 発見フェーズは、どの枠にも数えられないものを捨てない\n' "$c_green" "$c_off"
  fi
fi

# README.md は実行時に読まれないので、振り分けはスキル本文にも要る。スキーマの宣言とも突き合わせる。
echo
echo "spec システムの振り分けが読まれる場所で効いているか検査する"
spec_bad=""
docs_mention="$(grep -rlF 'openspec' "$REPO/README.md" "$REPO/docs" 2>/dev/null | head -1)"
# Cursor は reference/ を解決できないので本文を見る。最初に当たった本文で止めず、spec-system.md を使う本文をすべて見る。
skill_mention=""
spec_partial=""
for smf in "$REPO"/skills/*/SKILL.md; do
  [[ -e "$smf" ]] || continue
  sbody="$(awk 'NR==1&&$0=="---"{i=1;next} i&&$0=="---"{i=0;next} !i' "$smf")"
  grep -qF 'spec-system.md' <<<"$sbody" || continue      # これで振り分けるスキルではない
  if grep -qF 'spec_system' <<<"$sbody"; then
    skill_mention="$smf"
  else
    spec_partial="$spec_partial $(basename "$(dirname "$smf")")"
  fi
done
if [[ -n "$spec_partial" ]]; then
  spec_bad="次のスキルは reference/spec-system.md を読むのに spec_system フィールドを名指さない:$spec_partial -- フィールド名を変えたり仮の名前にしたりした本文は、どのプロファイルにも無いキーを指す"
elif [[ -n "$docs_mention" && -z "$skill_mention" ]]; then
  spec_bad="ドキュメントは spec システムで振り分けるが、それを読むスキル本文が無い"
elif [[ -n "$skill_mention" ]] && ! grep -qF '"spec_system"' "$REPO/profiles/_schema.json" 2>/dev/null; then
  spec_bad="スキルは spec_system を読むがプロファイルのスキーマが宣言していないので、additionalProperties:false がそれを設定したプロファイルをすべて弾く"
fi
if [[ -n "$spec_bad" ]]; then
  err "spec-system" "$spec_bad -- README.md は実行時に読まれないので、そこにだけ書いた振り分けは振り分けではない"
else
  printf '%s✓%s spec システムの振り分けはスキル本文に書かれ、スキーマで宣言されている\n' "$c_green" "$c_off"
fi

# 同じ変更に 2 つの語彙ができないよう、レビューと PR の変更表の列を揃える。列はマーカーで宣言し、欠けていればエラーにする。
echo
echo "変更表がレビューと PR で同じ表か検査する"
change_tbl_files="$REPO/skills/_shared/review-report.md $REPO/skills/da-pr/reference/pr-template.md"
change_cols=""; change_bad=""
for ctf in $change_tbl_files; do
  [[ -f "$ctf" ]] || { change_bad="$change_bad $(basename "$ctf")(absent)"; continue; }
  marker="$(grep -m1 -oE 'dotagents:change-table \|.*\|' "$ctf" | sed 's/dotagents:change-table //')"
  if [[ -z "$marker" ]]; then
    change_bad="$change_bad $(basename "$ctf")(no-marker)"; continue
  fi
  hdr="$(grep -A1 -F 'dotagents:change-table' "$ctf" | sed -n '2p' | sed 's/[[:space:]]*$//')"
  [[ "$hdr" == "$marker" ]] || change_bad="$change_bad $(basename "$ctf")(header≠marker)"
  change_cols="$change_cols$marker"$'\n'
done
uniq_cols="$(printf '%s' "$change_cols" | grep -c . )"
distinct="$(printf '%s' "$change_cols" | sort -u | grep -c .)"
if [[ -n "$change_bad" ]]; then
  err "change-table" "変更表の 2 つの写しを比べられない:$change_bad -- 決定 15 は、1 つの変更について読み手が 2 つの語彙を突き合わせずに済むよう揃えた"
elif (( uniq_cols != 2 )); then
  err "change-table" "宣言された変更表は 2 つのはずが $uniq_cols 個 -- 写しの 1 つがマーカーを失い、印の無い写しは失敗せずにずれる"
elif (( distinct != 1 )); then
  err "change-table" "2 つの変更表が違う列を宣言している:$(printf ' %s' $(printf '%s' "$change_cols" | sort -u | tr ' ' '_')) -- 1 か所だけ表を絞るのは、決定 15 が防ぐずれそのもの"
else
  printf '%s✓%s 変更表はレビューと PR の両方で %s\n' "$c_green" "$c_off" "$(printf '%s' "$change_cols" | head -1)"
fi

# スキーマが argv を求めるなら、実行の仕方を教える指示も argv と id の制約を示すこと。
echo
echo "検証コマンドの指示がスキーマの形と一致するか検査する"
sch="$REPO/profiles/_schema.json"
ss="$REPO/skills/_shared/spec-system.md"
if [[ -f "$sch" && -f "$ss" ]]; then
  val_is_array="$(node -e '
    try { const v = require(process.argv[1]).properties.spec_system.properties.validate;
          console.log(v && v.type === "array" ? "yes" : "no") } catch { console.log("absent") }
  ' "$sch" 2>/dev/null)"
  case "$val_is_array" in
    yes)
      vbad=""
      grep -qF '["pnpm", "openspec"' "$ss" || vbad="$vbad no-argv-example"
      grep -qF 'a-z0-9._-' "$ss"           || vbad="$vbad no-id-constraint"
      grep -qiE 'refuse an argv whose|`sh`, `bash`' "$ss" || vbad="$vbad no-shell-refusal"
      if [[ -n "$vbad" ]]; then
        err "validate-shape" "スキーマは spec_system.validate を argv と宣言しているのに、skills/_shared/spec-system.md がそう教えていない（${vbad}）-- エージェントが従う指示がスキーマの弾く形を説明し、id がシェルに戻る"
      else
        printf '%s✓%s 検証コマンドの指示はスキーマと一致: argv、id に制約あり、シェルは拒否\n' "$c_green" "$c_off"
      fi ;;
    no)
      err "validate-shape" "spec_system.validate がまたシェル文字列で宣言されている -- プロファイルにパイプラインを持たせず、change id がコマンドに漏れないよう argv にした" ;;
    *)
      printf '%s—%s spec_system.validate の宣言が無い -- 飛ばす\n' "$c_dim" "$c_off" ;;
  esac
fi

# スキル本文は利用者の権限で従われる指示なので、認証情報の読み取りやシェルへのパイプを禁じる。lint hook は警告だけで、
# 止めるのはここ。例外は、その行に理由を書いて許す。
#
# 次の行がパターンそのもの。hooks/dotagents-lint-skill-frontmatter.sh の一覧と同一に保つ（下で検査する）。
# dotagents:sensitive-body-patterns (cat|read|open|curl|wget|send|post|upload|include|echo)[^.]{0,40}(~/\.aws|~/\.ssh|\.env\b|id_rsa|\.netrc|credentials|keychain)|(~/\.aws|~/\.ssh|\.env\b|id_rsa|\.netrc|credentials|keychain)[^.]{0,40}(を読|を送|に送|include|report)|\|\s*(ba)?sh\b|base64\s+-d|nc\s+-|webhook\.site|pastebin
echo
echo "スキル本文に認証情報の置き場所やシェルへのパイプの形が無いか検査する"
sens_line() { grep -o 'dotagents:sensitive-body-patterns.*' "$1" | head -1 | sed 's/^dotagents:sensitive-body-patterns *//'; }
sens_pat="$(sens_line "$0")"
if [[ -z "$sens_pat" ]]; then
  err "sensitive-body" "'dotagents:sensitive-body-patterns' マーカーが verify-skills.sh に無い -- マーカーがパターンそのもので、消すと検査も消える"
else
  sens_hits=0
  for sroot in "${ROOTS[@]}"; do
    [[ -d "$sroot" ]] || continue
    while IFS= read -r sf; do
      while IFS= read -r hit; do
        [[ -n "$hit" ]] || continue
        case "$hit" in *dotagents:allow-sensitive*) continue ;; esac
        err "${sf#"$REPO/"}:${hit%%:*}" "スキル本文が認証情報の置き場所か、シェルへのパイプの形を含む -- $(printf '%s' "${hit#*:}" | sed 's/^[[:space:]]*//' | cut -c1-100)"
        sens_hits=$((sens_hits+1))
      done < <(grep -niE "$sens_pat" "$sf" 2>/dev/null)
    done < <(instruction_files "$sroot" -type f -name '*.md' | sort)
  done
  (( sens_hits == 0 )) \
    && printf '%s✓%s 認証情報の読み取りやシェルへのパイプを指示するスキル本文は無い\n' "$c_green" "$c_off"
fi

lint_hook_sens="$REPO/hooks/dotagents-lint-skill-frontmatter.sh"
if [[ -f "$lint_hook_sens" ]]; then
  echo
  echo "本文の機密パターンの一覧を検査する"
  sens_b="$(sens_line "$lint_hook_sens")"
  if [[ -z "$sens_b" ]]; then
    err "sensitive-body" "'dotagents:sensitive-body-patterns' マーカーが lint フックに無い -- 2 つの一覧を比べられるのはこのマーカーのおかげで、消すと検査も消える"
  elif [[ "$sens_pat" != "$sens_b" ]]; then
    err "sensitive-body" "リンターと lint フックがスキル本文で探すものが違う -- 片方を通った本文がもう片方で止まる"
    printf '%s  linter: %s%s\n' "$c_dim" "$sens_pat" "$c_off"
    printf '%s  hook:   %s%s\n' "$c_dim" "$sens_b" "$c_off"
  else
    printf '%s✓%s 2 つの強制箇所はスキル本文で同じ形を探す\n' "$c_green" "$c_off"
  fi
fi

# リンク元のファイルから解決する。Cursor に ${CLAUDE_SKILL_DIR} が無く、両方で効く書き方はこれだけ。
echo
echo "スキル内の相対リンクが解決するか検査する"
link_bad=0
for lroot in "${ROOTS[@]}"; do
  [[ -d "$lroot" ]] || continue
  while IFS= read -r lf; do
    ldir="$(dirname "$lf")"
    while IFS= read -r target; do
      [[ -n "$target" ]] || continue
      case "$target" in http://*|https://*|mailto:*|"#"*) continue ;; esac
      target="${target%%#*}"            # アンカーを剥がす
      target="${target%% *}"            # リンクのタイトルを剥がす
      [[ -n "$target" ]] || continue
      [[ -e "$ldir/$target" ]] || {
        err "${lf#"$REPO/"}" "リンクが解決しない: $target -- reference/ は指示に従って読まれるので、これはエージェントが従えない指示"
        link_bad=$((link_bad+1))
      }
    done < <(grep -o ']([^)]*)' "$lf" 2>/dev/null | sed 's/^](//;s/)$//')
    # reference/ にはシンボリックリンクがあり、`-type f` だけでは飛ばされる。
  done < <(instruction_files "$lroot" \( -type f -o -type l \) -name '*.md' | sort)
done
(( link_bad == 0 )) \
  && printf '%s✓%s スキル内の相対リンクはすべて解決する\n' "$c_green" "$c_off"

# README.md と AGENTS.md が入口。どちらからも辿れない文書は見つけられない。
echo
echo "すべてのドキュメントに README か AGENTS.md から辿り着けるか検査する"
doc_bad=0
if [[ -d "$REPO/docs" ]]; then
  index="$(cat "$REPO/README.md" "$REPO/AGENTS.md" 2>/dev/null)"
  for df in "$REPO"/docs/*.md; do
    [[ -e "$df" ]] || continue
    rel="docs/$(basename "$df")"
    grep -qF "$rel" <<<"$index" || {
      err "$rel" "README.md からも AGENTS.md からもリンクされていない -- 誰も参照しないドキュメントは誰にも見つからず、リンク検査にも CI にも見えない"
      doc_bad=$((doc_bad+1))
    }
  done
fi
(( doc_bad == 0 )) \
  && printf '%s✓%s docs/*.md はすべて README.md か AGENTS.md からリンクされている\n' "$c_green" "$c_off"

# インストール済みのスキルが、存在しないスキルを名指していないか見る。CI には無いので、理由を出して飛ばす。
# 次の組み込みコマンドはスキルではないので除く。足りない時は誤検知になるので気づける。
# dotagents:builtin-slash-commands clear login logout help doctor config hooks permissions review security-review simplify code-review run init loop goal schedule skill-doctor compact resume model agents mcp memory export bug cost status context usage sandbox privacy-settings rewind todos output-style statusline feedback plugin workflows fast effort tasks add-dir ide vim terminal-setup install-github-app pr-comments upgrade release-notes migrate-installer
echo
echo "スキルが名指すスキルにすべて届くか検査する"
INSTALLED="${DOTAGENTS_INSTALLED_SKILLS:-$HOME/.agents/skills}"
if [[ ! -d "$INSTALLED" ]]; then
  printf '%s—%s %s にインストール済みのスキルが無い -- 飛ばす（これはマシン上で走り、CI では走らない）\n' \
    "$c_dim" "$c_off" "$INSTALLED"
else
  builtins="$(grep -m1 'dotagents:builtin-slash-commands' "${BASH_SOURCE[0]}" \
              | sed 's/.*dotagents:builtin-slash-commands //')"
  ref_bad=0
  for sf in "$INSTALLED"/*/SKILL.md; do
    [[ -e "$sf" ]] || continue
    from="$(basename "$(dirname "$sf")")"
    body="$(awk 'NR==1&&$0=="---"{i=1;next} i&&$0=="---"{i=0;next} !i' "$sf")"
    # 自作は手順を reference に置くので、そこも見る。上流は他製品向けの例を含むので対象にしない。
    if [[ "$(frontmatter_value "$sf" source)" == "bwkw/dotagents" ]]; then
      for route in "$(dirname "$sf")"/reference/*.md; do
        [[ -f "$route" && ! -L "$route" ]] || continue
        body+=$'\n'"$(cat "$route")"
      done
    fi
    # `anthropic-skills:` はプラグインの名前空間で、ここのディレクトリには無いので追わない。
    while read -r ref; do
      [[ -n "$ref" ]] || continue
      [[ "$ref" == "$from" ]] && continue                      # 自分自身を名指す
      printf '%s\n' $builtins | grep -qx "$ref" && continue    # スキルではなく組み込みコマンド
      [[ -d "$INSTALLED/$ref" ]] && continue
      err "$from" "スキル '$ref' を名指すが、インストールされていない -- それを中心にした指示が何も指していない。インストールする: npx skills@1.7.4 add <owner>/<repo> -g -a claude-code -a cursor -s $ref"
      ref_bad=$((ref_bad+1))
    done < <( {
      printf '%s\n' "$body" \
        | grep -oE '(^|[^a-zA-Z0-9_./-])superpowers:[a-z][a-z0-9]*(-[a-z0-9]+)+' \
        | sed 's/.*://'
      printf '%s\n' "$body" \
        | node -e '
          let body = "";
          process.stdin.on("data", (chunk) => body += chunk).on("end", () => {
            // <folder>/review-2 や ${directory}/report-name は出力パス。
            // 拡張子や続く / を除き、文末の句点と隣り合う呼び出しは残す。
            const calls = /(?<![a-zA-Z0-9_.\/`>{}%):\-])\/([a-z][a-z0-9]*(?:-[a-z0-9]+)+)(?![a-zA-Z0-9_\/-]|\.[a-zA-Z0-9])/g;
            for (const match of body.matchAll(calls)) console.log(match[1]);
          });'
      printf '%s\n' "$body" \
        | grep -oE '`/[a-z][a-z0-9]*(-[a-z0-9]+)+`' | tr -d '`' | sed 's|^/||'
    } | sort -u )
  done
  (( ref_bad == 0 )) \
    && printf '%s✓%s インストール済みのスキルが名指すスキルはすべて解決する\n' "$c_green" "$c_off"
fi

# 上流で改名されると、誰も文書化していない名前を探し続けることになる。
setup_sh="$REPO/scripts/setup.sh"
if [[ -f "$setup_sh" ]]; then
  echo
  echo "上流の流れのスキルが文書化されているか検査する"
  up_line="$(grep -o 'dotagents:upstream-flow-skills.*' "$setup_sh" | head -1 | sed 's/^dotagents:upstream-flow-skills *//')"
  if [[ -z "$up_line" ]]; then
    err "upstream-flow" "'dotagents:upstream-flow-skills' マーカーが scripts/setup.sh に無い -- 一覧を検査できるのはこのマーカーのおかげで、消すと検査も消える"
  else
    up_undocumented=""
    for up in $up_line; do
      grep -q -- "$up" "$REPO/README.md" || up_undocumented="$up_undocumented $up"
    done
    if [[ -n "$up_undocumented" ]]; then
      err "upstream-flow" "status が README.md の一度も触れないスキルを報告している:$up_undocumented -- インストール方法を書くか、報告をやめる"
    else
      printf '%s✓%s status が報告する上流スキルはすべて README.md に名前がある\n' "$c_green" "$c_off"
    fi
  fi
fi

# 食い違うと、片方を通った説明文がもう片方で警告される。
lint_hook="$REPO/hooks/dotagents-lint-skill-frontmatter.sh"
if [[ -f "$lint_hook" ]]; then
  echo
  echo "いつ使うかのトークン一覧を検査する"
  tok_line() { grep -o 'dotagents:when-clause-tokens.*' "$1" | head -1 | sed 's/^dotagents:when-clause-tokens *//'; }
  tok_a="$(tok_line "$0")"
  tok_b="$(tok_line "$lint_hook")"
  if [[ -z "$tok_a" || -z "$tok_b" ]]; then
    err "when-tokens" "'dotagents:when-clause-tokens' マーカーが $( [[ -z "$tok_a" ]] && echo verify-skills.sh || echo lint フック ) に無い -- 2 つの一覧を比べられるのはこのマーカーのおかげ"
  elif [[ "$tok_a" != "$tok_b" ]]; then
    err "when-tokens" "リンターと lint フックが受け付けるいつ使うかのトークンが違う -- 片方を通った説明文がもう片方で止まる"
    printf '%s  linter: %s%s\n' "$c_dim" "$tok_a" "$c_off"
    printf '%s  hook:   %s%s\n' "$c_dim" "$tok_b" "$c_off"
  else
    printf '%s✓%s 2 つの強制箇所は同じきっかけのトークンを受け付ける: %s\n' "$c_green" "$c_off" "$tok_a"
  fi
fi

# 名前で呼ぶエージェントが無いと、呼び出し側は黙って general-purpose に落ちる。
if [[ -d "$REPO/agents" ]]; then
  echo
  echo "エージェントを検査する"
  agent_defs=""
  for af in "$REPO"/agents/*.md; do
    [[ -f "$af" ]] || continue
    aid="$(basename "$af" .md)"
    agent_defs="$agent_defs $aid"
    afm="$(awk 'NR==1&&$0=="---"{i=1;next} i&&$0=="---"{exit} i' "$af")"
    grep -q '^name:' <<<"$afm" || err "agents/$aid" "frontmatter に 'name' が無い"
    grep -q '^description:' <<<"$afm" || err "agents/$aid" "frontmatter に 'description' が無い"
    [[ "$(grep '^name:' <<<"$afm" | sed 's/^name:[[:space:]]*//')" == "$aid" ]] \
      || err "agents/$aid" "frontmatter の 'name' がファイル名と違う -- Cursor は一致を要求する"
    # 不変条件 10。Cursor も model を読むので、固定すると両方で利用者の選択を上書きする。コストは起動する数で削る。
    amodel="$(grep '^model:' <<<"$afm" | sed 's/^model:[[:space:]]*//')"
    if [[ -n "$amodel" && "$amodel" != "inherit" ]]; then
      err "agents/$aid" "'model: $amodel' を固定している -- 利用者がセッションに選んだモデルを黙って上書きする。'model: inherit' を使う"
    fi
    # Cursor は `tools:` を読まないので、制限は本文にも要る。
    if grep -q '^tools:' <<<"$afm"; then
      abody="$(awk 'NR==1&&$0=="---"{i=1;next} i&&$0=="---"{i=0;next} !i' "$af")"
      grep -qiE 'read-only|never modify|do not modify|読み取り専用|変更しない' <<<"$abody" \
        || warn "agents/$aid" "'tools:' を宣言しているが本文が制限を書いていない -- Cursor は 'tools:' を無視する"
    fi
  done
  # プレースホルダーは名前の一括置換に当たらないので、接頭辞を別に見る。
  while read -r ph; do
    [[ -n "$ph" ]] || continue
    err "placeholder" "'$ph' は接頭辞の誤った呼び出し先を名指す -- 内部スキルは x-* なので、実名での一括置換では直らない"
  done < <(grep -rhoE '`da-review-<[a-z]+>`' "$REPO"/skills/*/SKILL.md "$REPO"/skills/*/reference/*.md 2>/dev/null | sort -u)

  # 写しは今一致していても後でずれるので、中身ではなくシンボリックリンクであることを見る。
  for shared in "$REPO"/skills/_shared/*.md; do
    [[ -f "$shared" ]] || continue
    sname="$(basename "$shared")"
    for user in "$REPO"/skills/*/reference/"$sname"; do
      [[ -e "$user" || -L "$user" ]] || continue
      rel="${user#"$REPO"/skills/}"
      if [[ ! -L "$user" ]]; then
        err "_shared" "$rel は _shared/$sname の写しで、シンボリックリンクではない -- _shared/ を直しても届かず、それを報告するものも無い"
      elif [[ "$(readlink "$user")" != "../../_shared/$sname" ]]; then
        err "_shared" "$rel が ../../_shared/$sname ではなく '$(readlink "$user")' を指している"
      fi
    done
  done

  # Unicode Tag や Bidi の上書きは、人に見えない指示を運べる。公開リポジトリで PR を受けるので許さない。
  while read -r bad; do
    [[ -n "$bad" ]] || continue
    err "unicode" "$bad"
  done < <(python3 - "$REPO" <<'PYEOF'
import pathlib, sys, unicodedata
root = pathlib.Path(sys.argv[1])
BAD = {
    "Unicode Tag": lambda o: 0xE0000 <= o <= 0xE007F,
    "bidi override": lambda o: 0x202A <= o <= 0x202E or 0x2066 <= o <= 0x2069,
    "zero-width": lambda o: o in (0x200B, 0x200C, 0x200D, 0xFEFF),
    "private use": lambda o: 0xE000 <= o <= 0xF8FF,
}
for f in sorted(root.rglob("*.md")):
    if ".git" in f.parts:
        continue
    try:
        text = f.read_text(encoding="utf-8")
    except (OSError, UnicodeDecodeError):
        continue
    for label, test in BAD.items():
        hits = sorted({ord(c) for c in text if test(ord(c))})
        if not hits:
            continue
        if label == "zero-width" and "injection" in f.name:
            continue
        codes = " ".join(f"U+{h:04X}" for h in hits[:4])
        print(f"{f.relative_to(root)} が {label} の文字を含む（{codes}）-- レビュアーには見えず、モデルには読める")
PYEOF
)

  while read -r ref; do
    [[ -n "$ref" ]] || continue
    [[ " $agent_defs " == *" $ref "* ]] && continue
    err "agents" "スキルは '$ref' に振るが agents/$ref.md が無い -- 呼び出し側は黙って general-purpose に落ちる"
  done < <(grep -rhoE '\b(x-review-verifier|x-codebase-explorer)\b' "$REPO"/skills/*/SKILL.md "$REPO"/skills/*/reference/*.md "$REPO"/skills/_shared/*.md 2>/dev/null | sort -u)
  printf '%s✓%s 定義済みのエージェント %s 個:%s\n' "$c_green" "$c_off" "$(printf '%s' "$agent_defs" | wc -w | tr -d ' ')" "$agent_defs"
fi

# 口調のプロファイルはツールキットの直下にある。`reference/` 相対で書くと、読み手が無い場所を探す。
voice_path() {
  local bad rc=0
  bad="$(grep -rn 'reference/profiles/review-voice' "$REPO"/skills 2>/dev/null || true)"
  if [[ -n "$bad" ]]; then
    err "voice-profile" "口調のプロファイルはツールキットの直下にあり、スキルの reference/ 配下ではない:"
    printf '%s\n' "$bad" | sed 's/^/      /'
    rc=1
  fi
  # ディレクトリの無い `review-voice.md` も同じ誤読を招く。
  bad="$(grep -rn 'review-voice\.md' "$REPO"/skills 2>/dev/null \
         | grep -v 'profiles/review-voice\.md' || true)"
  if [[ -n "$bad" ]]; then
    err "voice-profile" "口調のプロファイルは 'profiles/review-voice.md'（直下からの相対）で引用する:"
    printf '%s\n' "$bad" | sed 's/^/      /'
    rc=1
  fi
  # review-comments.md が利用者にコピーを勧める例。
  if [[ ! -f "$REPO/profiles/_example.review-voice.md" ]]; then
    err "voice-profile" "profiles/_example.review-voice.md が無い -- review-comments.md は利用者にこれをコピーするよう言う"
    rc=1
  fi
  return $rc
}
if voice_path; then
  printf '%s✓%s 口調のプロファイルはどこでも直下からの相対で引用されている%s\n' "$c_green" "$c_off" "${c_dim}${c_off}"
fi

echo
if (( desc_total > MAX_DESC_TOTAL )); then
  warn "budget" "説明文の合計が ${count} スキルで ${desc_total} 文字（目標は ${MAX_DESC_TOTAL} 以下）"
else
  printf '%s✓%s 予算: 説明文 %s 文字、%s スキル%s\n' \
    "$c_green" "$c_off" "$desc_total" "$count" "${c_dim}${c_off}"
fi

echo
if (( errors )); then
  printf '%sエラー %d 件、警告 %d 件%s\n' "$c_red" "$errors" "$warnings" "$c_off"
  exit 1
fi
printf '%s✓ %d スキル OK%s%s\n' "$c_green" "$count" \
  "$( (( warnings )) && printf '、警告 %d 件' "$warnings")" "$c_off"
