#!/usr/bin/env node
// 有限の状態を幅優先で全部たどり、決まりを破る最短の操作順を出す。書き方は formal-methods.md。
//
//   node explore-states.mjs <モデル.mjs> [--max 200000]
//
// 終了コード: 0 全状態で成り立つ / 1 反例 / 2 未完了か実行失敗（成り立つとは言えない）
import path from "node:path";
import { pathToFileURL } from "node:url";
import { isDeepStrictEqual } from "node:util";

const fail = (message) => { console.error(`未完了: ${message}`); process.exit(2); };

try {
  const [file, flag, limit] = process.argv.slice(2);
  const max = flag === "--max" ? Number(limit) : 200000;
  if (!file || !(max > 0)) fail("使い方: explore-states.mjs <モデル.mjs> [--max 件数]");
  const { init, next, always, done } = await import(pathToFileURL(path.resolve(file)));
  if (!Array.isArray(init) || !init.length) fail("init に初期状態の配列が無い");
  if (!always || !Object.keys(always).length) fail("always に決まりが無い");

  // 状態は JSON で見分ける。Set や undefined は消えて別の状態と混ざるので、先に弾く。
  const keyOf = (state) => {
    const key = JSON.stringify(state);
    if (key === undefined || !isDeepStrictEqual(JSON.parse(key), state)) fail("状態を JSON で表せない（Set・Map・Date・undefined は使えない）");
    return key;
  };
  const seen = new Map(); // 状態 -> [前の状態, 操作]
  const queue = [];
  const actions = new Set();
  const visit = (state, from, action) => {
    const key = keyOf(state);
    if (seen.has(key)) return;
    seen.set(key, [from, action]);
    queue.push(key);
  };
  const counterexample = (key, reason) => {
    const steps = [];
    for (let k = key; k !== null; k = seen.get(k)[0]) steps.unshift(`  ${seen.get(k)[1]} → ${k}`);
    console.log(`反例: ${reason}\n${steps.join("\n")}`);
    process.exit(1);
  };

  for (const state of init) visit(state, null, "初期状態");
  for (let i = 0; i < queue.length; i++) {
    if (i >= max) fail(`${max} 状態で打ち切った。モデルの個数や回数を減らすか --max を上げる`);
    const key = queue[i];
    // 毎回読み直す。モデルが状態を書き換えても、ほかの判定に響かない。
    for (const [name, holds] of Object.entries(always)) {
      if (holds(JSON.parse(key)) !== true) counterexample(key, name);
    }
    const moves = next(JSON.parse(key));
    if (!moves.length && done && done(JSON.parse(key)) !== true) counterexample(key, "行き止まり（done でない状態から進めない）");
    for (const [action, state] of moves) { actions.add(action); visit(state, key, action); }
  }
  console.log(`成立: 全 ${queue.length} 状態で ${Object.keys(always).join("、")}\n通った操作: ${[...actions].join("、") || "なし"}`);
} catch (error) {
  fail(error?.stack ?? String(error));
}
