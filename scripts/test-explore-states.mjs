#!/usr/bin/env node
// 探索器が反例・行き止まり・未完了を成功と取り違えないことを、実際の CLI で確かめる。
import { test, after } from "node:test";
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { mkdtempSync, writeFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";

// 使う側と同じく、スキルの reference/ にあるリンクから呼ぶ。
const cli = path.join(path.dirname(fileURLToPath(import.meta.url)), "../skills/da-review/reference/explore-states.mjs");
const dir = mkdtempSync(path.join(tmpdir(), "explore-"));
after(() => rmSync(dir, { recursive: true, force: true }));
let n = 0;
const run = (source, ...args) => {
  const file = path.join(dir, `m${n++}.mjs`);
  writeFileSync(file, source);
  const r = spawnSync(process.execPath, [cli, file, ...args], { encoding: "utf8", timeout: 20000 });
  return { code: r.status, out: r.stdout + r.stderr };
};

// 送信 → 応答消失 → 再送。サーバーが同じキーを見分けるかだけを変える。
const retry = (dedupe) => `
export const init = [{ client: "未送信", created: 0, left: 2 }];
export const next = (s) => {
  if (s.client === "完了" || s.left === 0) return [];
  const created = ${dedupe} && s.created ? s.created : s.created + 1;
  return [
    ["送信して応答を受け取る", { client: "完了", created, left: s.left - 1 }],
    ["送信したが応答が消える", { client: "未確認", created, left: s.left - 1 }],
  ];
};
export const always = { "作成は 1 件まで": (s) => s.created <= 1 };
`;

test("反例を最短の操作順で出し、終了コード 1", () => {
  const r = run(retry(false));
  assert.equal(r.code, 1, r.out);
  assert.match(r.out, /作成は 1 件まで/);
  assert.match(r.out, /応答が消える[\s\S]*送信/);
  assert.match(r.out, /"created":2/);
});
test("直したモデルは全状態を調べ終え、終了コード 0", () => {
  const r = run(retry(true));
  assert.equal(r.code, 0, r.out);
  assert.match(r.out, /全 \d+ 状態/);
});
test("上限に達したら成功にせず、終了コード 2", () => {
  const r = run(`export const init=[0]; export const next=(s)=>[["足す",s+1]]; export const always={ok:()=>true};`, "--max", "50");
  assert.equal(r.code, 2, r.out);
  assert.match(r.out, /未完了/);
});
test("終わっていない状態から進めなくなるのを反例にする", () => {
  const r = run(`export const init=["開始"]; export const next=(s)=>s==="開始"?[["待つ","処理中"]]:[]; export const always={ok:()=>true}; export const done=(s)=>s==="完了";`);
  assert.equal(r.code, 1, r.out);
  assert.match(r.out, /行き止まり/);
});
for (const [name, source, reason] of [
  ["決まりが無い", `export const init=[0]; export const next=()=>[]; export const always={};`, /always/],
  ["初期状態が無い", `export const init=[]; export const next=()=>[]; export const always={ok:()=>true};`, /init/],
  ["JSON で区別できない状態", `export const init=[{a:new Set([1])}]; export const next=()=>[]; export const always={ok:()=>true};`, /JSON/],
  ["モデルの例外", `export const init=[0]; export const next=()=>{throw new Error("壊れた")}; export const always={ok:()=>true};`, /壊れた/],
]) test(`${name}は実行失敗で、終了コード 2`, () => {
  const r = run(source);
  assert.equal(r.code, 2, r.out);
  assert.match(r.out, reason);
});
test("真偽値でない判定を成功にしない", () => {
  const r = run(`export const init=[0]; export const next=()=>[]; export const always={書き忘れ:()=>{}};`);
  assert.equal(r.code, 1, r.out);
  assert.match(r.out, /反例: 書き忘れ/);
});
