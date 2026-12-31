#!/usr/bin/env bash
# コードを編集したセッションのターンだけを、頼まれなくても検査することを確かめる。
#
# 編集の hook・gate.sh・Stop hook の 3 つを本物のまま通す。リポジトリとプロファイルは使い捨て。

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
AUTO="$ROOT/hooks/dotagents-auto-arm.sh"
STOP="$ROOT/hooks/dotagents-verify-gate.sh"
GATE_SH="$ROOT/scripts/gate.sh"
TMP="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT
export DOTAGENTS_GATE_DIR="$TMP/gate" DOTAGENTS_PROFILES="$TMP/profiles"
unset DOTAGENTS_GATE_DRY

pass=0; fail=0
ok() { printf '✓ %s\n' "$1"; pass=$((pass+1)); }
no() { printf '✗ %s\n' "$1"; fail=$((fail+1)); }
check() { [[ "$2" == "$3" ]] && ok "$1" || no "$1（期待 $2、実際 $3）"; }

REPO="$TMP/my repo"
mkdir -p "$REPO/src" "$TMP/profiles"
git -C "$REPO" init -q
git -C "$REPO" remote add origin git@github.com:example/scratch.git
echo hello > "$REPO/src/a.txt"; echo 'ignored/' > "$REPO/.gitignore"
commit() { git -C "$1" add -A; git -C "$1" -c user.email=t@t -c user.name=t commit -qm "${2:-c}"; }
commit "$REPO" init

# チェックは「どのツリーで走ったか」を残す。走ったこと自体を観測するため。
# 自動で走るのは "auto": true のチェックだけなので、既定のチェックに付けておく。
profile() { # <チェックの cmd> [gate:true の追加チェック]
  cat > "$TMP/profiles/scratch.json" <<JSON
{ "match": { "remote": "example/scratch" },
  "checks": [ { "id": "main", "cmd": "pwd >> '$TMP/ran'; $1", "gate": true, "agent_may_run": true, "auto": true }${2:+, $2} ] }
JSON
}
reset() { rm -rf "$DOTAGENTS_GATE_DIR" "$TMP/ran"; git -C "$REPO" checkout -q -- .; git -C "$REPO" clean -fdq; profile "${1:-true}"; }
ran() { [[ -f "$TMP/ran" ]] && wc -l < "$TMP/ran" | tr -d ' ' || echo 0; }

edit() { # <session> <file> [tool]
  mkdir -p "$(dirname "$2")"; echo "edit $1" >> "$2"
  node -e 'console.log(JSON.stringify({hook_event_name:"PostToolUse",session_id:process.argv[1],cwd:process.argv[3],tool_name:process.argv[4],tool_input:{file_path:process.argv[2]}}))' \
    "$1" "$2" "$TMP" "${3:-Edit}" | bash "$AUTO" >"$TMP/edit.out" 2>"$TMP/edit.err"
}
bash_tool() { # <session> <cwd> <command>
  ( cd "$2" && bash -c "$3" )
  node -e 'console.log(JSON.stringify({hook_event_name:"PostToolUse",session_id:process.argv[1],cwd:process.argv[2],tool_name:"Bash",tool_input:{command:process.argv[3]}}))' \
    "$1" "$2" "$3" | bash "$AUTO" >"$TMP/edit.out" 2>"$TMP/edit.err"
}
stop() { # <session> <dir> [stop_hook_active]
  node -e 'console.log(JSON.stringify({hook_event_name:"Stop",session_id:process.argv[1],cwd:process.argv[2],stop_hook_active:process.argv[3]==="1"}))' \
    "$1" "$2" "${3:-0}" > "$TMP/stop.$1.json"   # パイプだと、読まずに終わる hook への書き込み失敗が混ざる
  bash "$STOP" <"$TMP/stop.$1.json" >"$TMP/out" 2>"$TMP/err"
  echo $?
}
status() { bash "$GATE_SH" status "${1:-$REPO}" | head -1 | cut -d' ' -f1-2 | sed 's/ *$//'; }

echo "auto-arm"

reset false
check "編集していないセッションは止めない" 0 "$(stop A "$REPO")"
check "   検査も走らせない" 0 "$(ran)"

reset false
edit A "$REPO/src/a.txt"
check "編集の hook は、作業を止めず何も出力しない" "" "$(cat "$TMP/edit.out" "$TMP/edit.err")"
check "編集したセッションは、検査が赤なら止める" 2 "$(stop A "$REPO")"
grep -q 'main' "$TMP/err" && ok "   落ちたチェックを伝える" || no "   落ちたチェックが分からない"
check "同じツリーで質問しただけの別セッションは止めない" 0 "$(stop B "$REPO")"
check "   別セッションの分の検査は走らせない" 1 "$(ran)"

reset true
edit A "$REPO/src/a.txt"
check "緑なら通す" 0 "$(stop A "$REPO")"
check "緑になった後の質問のターンでは検査しない" 0 "$(stop A "$REPO")"
check "   検査は編集したターンの 1 回だけ" 1 "$(ran)"
edit A "$REPO/src/a.txt"; stop A "$REPO" >/dev/null
check "次に編集したターンでは、また検査する" 2 "$(ran)"

reset false
edit A "$REPO/src/a.txt"; edit B "$REPO/src/a.txt"
check "2 つ目に編集したセッションも止める" 2 "$(stop B "$REPO")"

reset true
edit A "$REPO/src/a.txt"; edit B "$REPO/src/a.txt"
stop A "$REPO" >/dev/null; stop B "$REPO" >/dev/null
check "片方が緑で終わっても、もう片方の編集は検査する" 2 "$(ran)"
check "   両方が終わればゲートは外れる" "not armed" "$(status)"

# worktree を並べて使うのが普段の形。片方の編集で、もう片方のターンを止めてはならない。
reset false
git -C "$REPO" worktree add -q --detach "$TMP/wt" 2>/dev/null
edit A "$TMP/wt/src/a.txt"
check "編集した worktree では止める" 2 "$(stop A "$TMP/wt")"
check "本体に居たまま worktree を編集したセッションも止める" 2 "$(stop A "$REPO")"
check "   本体に居る別セッションは止めない" 0 "$(stop B "$REPO")"
edit B "$REPO/src/a.txt"
check "本体で編集したセッションも、自分のツリーで止める" 2 "$(stop B "$REPO")"
git -C "$TMP/wt" checkout -q -- .

# 自分で頼んだゲートは、従来どおり全 worktree と全セッションに効く。
reset false
edit A "$REPO/src/a.txt"
bash "$GATE_SH" arm "$REPO" >/dev/null
check "手動で掛け直したら、別セッションも止める" 2 "$(stop B "$REPO")"
check "   worktree も継ぐ" 2 "$(stop B "$TMP/wt")"
profile true
stop A "$REPO" >/dev/null
check "手動のゲートは緑でも外れない" "armed" "$(status | cut -d' ' -f1)"
edit A "$TMP/wt/src/a.txt"
profile false
check "手動のゲートがある worktree の編集で、別のゲートを作らない" 1 "$(ls "$DOTAGENTS_GATE_DIR"/*/ACTIVE | wc -l | tr -d ' ')"
git -C "$TMP/wt" checkout -q -- .

# 自動の後に本体で手動を掛けた場合も、worktree では手動が優先する。
reset false
edit A "$TMP/wt/src/a.txt"
bash "$GATE_SH" arm "$REPO" >/dev/null
check "自動が先でも、worktree の別セッションに手動のゲートが効く" 2 "$(stop B "$TMP/wt")"
git -C "$TMP/wt" checkout -q -- .

# 毎ターン走らせるのは "auto": true のチェックだけ。{files} で絞っても遅いチェックはあるので、軽さは推測しない。
heavy() { printf '{ "id": "%s", "cmd": "echo %s >> \u0027%s/heavy\u0027; %s", "gate": true, "agent_may_run": true%s }' "$1" "$1" "$TMP" "$2" "${3:-}"; }
reset
profile true "$(heavy whole false), $(heavy narrowed 'false {files}'), { \"id\": \"typecheck\", \"cmd\": \"true\", \"gate\": true, \"agent_may_run\": false, \"delegate_reason\": \"8GB\" }"
rm -f "$TMP/heavy"
edit A "$REPO/src/a.txt"
check "自動では、印の無いチェックと委任のチェックで止めない" 0 "$(stop A "$REPO")"
check "   印のあるチェックは走る" 1 "$(ran)"
[[ ! -e "$TMP/heavy" ]] && ok "   印の無いチェックは走らせない" || no "   走った: $(tr '\n' ' ' <"$TMP/heavy")"
check "   毎ターン同じ表示を出さない" "" "$(cat "$TMP/out" "$TMP/err")"
grep -q 'da-verify.*whole.*narrowed.*typecheck' "$DOTAGENTS_GATE_DIR/trace.log" && ok "   走らせなかったチェックを trace.log に残す" || no "   記録が無い: $(tail -1 "$DOTAGENTS_GATE_DIR/trace.log")"
bash "$GATE_SH" verify "$REPO" >"$TMP/out" 2>&1
grep -q whole "$TMP/heavy" 2>/dev/null && ok "   gate.sh verify は印の無いチェックも走らせる" || no "   verify が印の無いチェックを飛ばした"
rm -f "$TMP/heavy"; bash "$GATE_SH" arm "$REPO" >/dev/null
check "手動なら、印の無いチェックも走らせて止める" 2 "$(stop A "$REPO")"
grep -q whole "$TMP/heavy" 2>/dev/null && ok "   止めたのは印の無いチェック" || no "   印の無いチェックが走っていない"

reset
profile true '{ "id": "typecheck", "cmd": "true", "gate": true, "agent_may_run": false, "delegate_reason": "8GB" }'
bash "$GATE_SH" arm "$REPO" >/dev/null
check "手動なら、委任のチェックは従来どおり止める" 2 "$(stop A "$REPO")"

reset
cat > "$TMP/profiles/scratch.json" <<JSON
{ "match": { "remote": "example/scratch" }, "checks": [ $(heavy whole false) ] }
JSON
edit A "$REPO/src/a.txt"
check "印のあるチェックが 1 つも無ければ、自動では掛けない" "not armed" "$(status)"

reset false
node -e 'const f=process.argv[1],p=JSON.parse(require("fs").readFileSync(f));p.checks[0].paths=["docs/**"];require("fs").writeFileSync(f,JSON.stringify(p))' "$TMP/profiles/scratch.json"
edit A "$REPO/src/a.txt"
check "自動では、受け持つチェックが無くても止めない" 0 "$(stop A "$REPO")"
check "   表示も出さない" "" "$(cat "$TMP/out" "$TMP/err")"

# 同じターンでコミットまで進むのが普段の流れ。HEAD 相対だと、検査すべき変更が消える。
reset
profile 'true {files}; for f in {files}; do [ $f = src/a.txt ] && exit 1; done; true'
edit A "$REPO/src/a.txt"; commit "$REPO" edited
check "同じターンでコミットしても、その変更を検査する" 2 "$(stop A "$REPO")"

reset false
bash_tool A "$REPO" "ls > /dev/null 2>&1"
check "Bash で読んだだけなら掛けない" "not armed" "$(status)"
bash_tool A "$REPO/src" "printf 'x' >> a.txt"
check "Bash で書き換えたら掛ける" 2 "$(stop A "$REPO")"
# 作業場所と違うリポジトリを直す時は `cd <場所> && …` と書く。cwd だけを見ると、その編集に気づかない。
for to in "cd '$REPO'" "cd \"$REPO\"" "cd ${REPO// /\\ }" "cd 'my repo'" "true; cd '$REPO/src' && cd .." "R='$REPO'; cd \"\$R\""; do
  reset false
  bash_tool A "$TMP" "$to && echo x >> src/a.txt"
  check "別の場所へ移って書き換えても掛ける: ${to//$TMP/…}" 2 "$(stop A "$TMP")"
done
reset false
bash_tool A "$TMP" "git -C '$REPO' mv src/a.txt src/b.txt"
check "git -C で別のリポジトリを変えても掛ける" 2 "$(stop A "$TMP")"
git -C "$REPO" reset -q --hard
reset false
bash_tool A "$TMP" "cd '$REPO' && cat src/a.txt > /dev/null"
check "別の場所へ移って読んだだけなら掛けない" "not armed" "$(status)"
reset false
bash_tool A "$TMP" "cd '$TMP/no such dir' 2>/dev/null; cd '$REPO' && echo x >> src/a.txt"
check "無い場所が混ざっても、残りを見る" 2 "$(stop A "$TMP")"

reset false
edit A "$REPO/ignored/note.txt"
check "git が無視するファイルでは掛けない" "not armed" "$(status)"
edit A "$TMP/elsewhere/note.txt"
check "リポジトリの外のファイルでは掛けない" 0 "$(stop A "$REPO")"
edit A "$REPO/new dir/新しい.txt"
check "空白や日本語を含む新規ファイルでも掛ける" 2 "$(stop A "$REPO")"

reset false
rm "$TMP/profiles/scratch.json"
edit A "$REPO/src/a.txt"
check "プロファイルが無ければ掛けない" "not armed" "$(status)"

# 諦めたゲートが次のセッションでも開いたままだと、自動は 1 回の失敗で永久に効かなくなる。
reset false
edit A "$REPO/src/a.txt"
stop A "$REPO" >/dev/null; stop A "$REPO" >/dev/null; stop A "$REPO" >/dev/null
check "3 回失敗したら、そのセッションは解放する" 0 "$(stop A "$REPO")"
grep -q '未検証' "$TMP/out" && ok "   解放は緑ではないと伝える" || no "   解放したことを黙っている"
edit A "$REPO/src/a.txt"
check "   同じセッションの編集では数え直さない（終われなくなるため）" 0 "$(stop A "$REPO")"
edit B "$REPO/src/a.txt"
check "次のセッションが編集したら、また止める" 2 "$(stop B "$REPO")"

# 掛けたセッションが落ちた後。手動で掛け直したゲートに、自動の性質が残ってはならない。
reset false
edit A "$REPO/src/a.txt"
DOTAGENTS_GATE_NOW=$(( $(date +%s) + 13*3600 )) bash "$GATE_SH" gc >/dev/null
bash "$GATE_SH" arm "$REPO" >/dev/null
check "期限切れの後に手動で掛けたら、別セッションも止める" 2 "$(stop B "$REPO")"

# Cursor は afterFileEdit で {file_path, conversation_id} を送り、stop には cwd が無い。
reset false
echo x >> "$REPO/src/a.txt"
printf '{"hook_event_name":"afterFileEdit","conversation_id":"C","file_path":"%s","edits":[]}' "$REPO/src/a.txt" | bash "$AUTO" >/dev/null 2>&1
edit A "$TMP/wt/src/a.txt"
printf '{"hook_event_name":"stop","conversation_id":"C","status":"completed","loop_count":0}' | (cd "$TMP" && bash "$STOP" >"$TMP/out" 2>"$TMP/err")
grep -q 'followup_message' "$TMP/out" && grep -q "main" "$TMP/out" \
  && ok "Cursor でも、自分が編集したリポジトリの赤を伝える" || no "Cursor に届かない: $(cat "$TMP/out" "$TMP/err")"

echo x >> "$TMP/wt/src/a.txt"
printf '{"hook_event_name":"afterFileEdit","conversation_id":"C","file_path":"%s","edits":[]}' "$TMP/wt/src/a.txt" | bash "$AUTO" >/dev/null 2>&1
printf '{"hook_event_name":"stop","conversation_id":"C","status":"completed","loop_count":0}' | (cd "$TMP" && bash "$STOP" >"$TMP/out" 2>"$TMP/err")
grep -q '判定できなかった' "$TMP/out" && no "Cursor で 2 か所を編集すると、どちらも検査しない" \
  || { grep -q followup_message "$TMP/out" && ok "Cursor で 2 か所を編集しても、1 つずつ検査する" || no "Cursor で 2 か所を編集すると、何も伝えない"; }

git -C "$TMP/wt" checkout -q -- .

# 検査している間に手動で掛け直されたら、緑でも手動のゲートを外してはならない。
reset; profile "touch '$TMP/started'; sleep 2"; rm -f "$TMP/started"
edit A "$REPO/src/a.txt"
stop A "$REPO" >/dev/null & stopper=$!
for _ in 1 2 3 4 5 6 7 8 9 10; do [[ -e "$TMP/started" ]] && break; sleep 0.2; done
bash "$GATE_SH" arm "$REPO" >/dev/null; wait "$stopper"
check "検査中に手動へ切り替えたら、緑でも外さない" "armed" "$(status | cut -d' ' -f1)"

changed_check='true {files}; for f in {files}; do [ $f = src/a.txt ] && exit 1; done; true'
reset; profile "$changed_check"
edit A "$REPO/src/a.txt"
git -C "$REPO" -c user.email=t@t -c user.name=t commit -qa --amend -m amended
check "編集を amend で取り込んでも、その変更を検査する" 2 "$(stop A "$REPO")"

reset; profile "$changed_check"
edit A "$REPO/src/a.txt"; commit "$REPO" edited-again
bash "$GATE_SH" arm "$REPO" >/dev/null
check "コミットした後に手動へ切り替えても、その変更を検査する" 2 "$(stop A "$REPO")"

reset false
edit A "$REPO/src/a.txt"
for dir in "$DOTAGENTS_GATE_DIR"/*/; do :; done   # 掛かっていなくても、作業フォルダには書かない
echo 1000 > "$dir/HEARTBEAT"
edit B "$REPO/src/a.txt"
[[ "$(cat "$dir/HEARTBEAT")" -gt 1000 ]] && ok "編集するたびに期限を延ばす" || no "編集中のゲートが期限切れになる"

reset false
touch -t 202001010000 "$REPO/old.txt"
bash_tool A "$REPO" "mv old.txt src/moved.txt"
check "更新時刻が変わらない mv でも掛ける" 2 "$(stop A "$REPO")"

reset false
echo x >> "$REPO/src/a.txt"
node -e 'console.log(JSON.stringify({hook_event_name:"PostToolUse",session_id:"A",turn_id:"t",cwd:process.argv[1],tool_name:"apply_patch",tool_input:{command:"*** Begin Patch\n*** Update File: ignored/n.md\n+x\n*** Update File: src/a.txt\n+x\n*** End Patch"}}))' "$REPO" | bash "$AUTO"
check "Codex のパッチは、2 つ目以降のファイルも見る" 2 "$(stop A "$REPO")"

printf 'not json' | bash "$AUTO" >"$TMP/out" 2>&1
check "壊れた入力でも編集を妨げない" 0 "$?"
bash "$AUTO" <&- >"$TMP/out" 2>&1
check "stdin が閉じていても終わる" 0 "$?"

echo
(( fail )) && { printf '成功 %d 件、失敗 %d 件\n' "$pass" "$fail"; exit 1; }
printf '✓ 成功 %d 件\n' "$pass"
