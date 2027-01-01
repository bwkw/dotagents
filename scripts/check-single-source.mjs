#!/usr/bin/env node
// 同じ決まりが 2 つのファイルに書かれていたら落とす。片方だけ直され、読む順で結論が変わるのを防ぐ。
//
// 1. 写し: 別のファイルに、ほぼ同じ文がある。
// 2. 定義元: `<!-- dotagents:owns 語句 -->` を書いたファイルだけが、その語句を使える。
//    しきい値や条件の並びのように、短くて 1 では拾えないものに付ける。
// 3. 避けられない写し: `<!-- dotagents:copy 名前 -->` を付けた行は、同じ名前の行すべてと一字一句同じにする。
//    参照先を開く前に要る行（置き場所の解決）と、単独で渡されるエージェント定義だけに使う。
//
// 言い換えた写しは見つけられない。言い換えやすい条件には owns を付ける。
import { execFileSync } from 'node:child_process'
import { lstatSync, readFileSync } from 'node:fs'
import { join, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const root = resolve(process.argv[2] ?? join(fileURLToPath(import.meta.url), '../..'))
const MIN = 20 // これより短い文は、見出しや決まり文句の一致が混じる
const SAME = 0.75 // 短い側の 3 文字組のうち、相手にもある割合

// 決定の記録は当時の規則を書き残すものなので、写しに数えない。見出しも数えない。
const files = execFileSync('git', ['ls-files', '-co', '--exclude-standard', '--', '*.md'], { cwd: root, encoding: 'utf8' })
  .split('\n')
  .filter((f) => /^(skills|agents)\/|^(AGENTS|README|CONTRIBUTING)\.md$|^docs\/(design|harness-facts)\.md$/.test(f))
  .filter((f) => { try { return lstatSync(join(root, f)).isFile() } catch { return false } })
  .sort()

const squash = (s) => s.replace(/<!--.*?-->|\]\([^)]*\)|https?:\/\/\S+|\$\{CLAUDE_SKILL_DIR\}\/reference\//g, '').replace(/[\s*`>#|[\]_-]/g, '')
const prose = (s) => squash(s.replace(/`[^`]*`|\[[^\]]*\]\(https?:[^)]*\)/g, '')) // 同じファイル名・コマンド・出典を挙げただけの文は写しではない
const units = []
const copies = new Map()
const owns = []
const lines = []
for (const file of files) {
  const text = readFileSync(join(root, file), 'utf8')
  const front = text.startsWith('---\n') ? text.slice(4, text.indexOf('\n---', 4)).split('\n').length + 2 : 0
  let code = false
  text.split('\n').forEach((line, i) => {
    if (/^\s*```/.test(line)) { code = !code; return }
    if (code || i < front || line.startsWith('#')) return
    const at = `${file}:${i + 1}`
    const marks = line.replace(/`[^`]*`/g, '') // 印の書き方を説明している所は、印ではない
    for (const m of marks.matchAll(/<!-- dotagents:owns (.+?) -->/g)) owns.push({ file, at, phrase: m[1] })
    const copy = marks.match(/<!-- dotagents:copy (.+?) -->/)
    if (copy) {
      const same = copies.get(copy[1]) ?? []
      copies.set(copy[1], [...same, { at, line }])
      return
    }
    lines.push({ file, at, text: squash(line) })
    for (const part of line.split(/(?<=。)|\|/)) {
      const t = prose(part)
      if (t.length >= MIN) units.push({ file, at, t, grams: new Set(Array.from({ length: t.length - 2 }, (_, k) => t.slice(k, k + 3))) })
    }
  })
}

const errors = []
const seen = new Map()
for (const [j, b] of units.entries()) {
  const shared = new Map()
  for (const g of b.grams) for (const i of seen.get(g) ?? []) shared.set(i, (shared.get(i) ?? 0) + 1)
  for (const [i, n] of shared) {
    const a = units[i]
    if (a.file !== b.file && n / Math.min(a.grams.size, b.grams.size) >= SAME) errors.push(`写し: ${a.at} と ${b.at}\n    ${a.t.slice(0, 90)}\n    ${b.t.slice(0, 90)}`)
  }
  for (const g of b.grams) seen.has(g) ? seen.get(g).push(j) : seen.set(g, [j])
}
const owner = new Map()
for (const { file, at, phrase } of owns) {
  if (owner.has(phrase)) errors.push(`定義元が 2 つ: 「${phrase}」 ${owner.get(phrase)} と ${at}`)
  owner.set(phrase, at)
  const p = squash(phrase)
  for (const l of lines) if (l.file !== file && l.text.includes(p)) errors.push(`定義元以外での使用: 「${phrase}」は ${at} で決めている。${l.at} では書かずに ${at} を参照する`)
}

for (const [name, same] of copies) {
  if (same.length < 2) errors.push(`写しの相手がいない: ${name} ${same[0].at}`)
  for (const c of same.slice(1)) if (c.line !== same[0].line) errors.push(`写しがずれている: ${name} ${same[0].at} と ${c.at}`)
}

if (errors.length) {
  console.error(errors.join('\n'))
  console.error(`✗ ${errors.length} 件。決まりは 1 つのファイルだけに書き、ほかのファイルからはそこを参照する`)
  process.exitCode = 1 // process.exit() はパイプへの出力を途中で切る
} else console.log(`✓ ${files.length} ファイルに写しは無く、定義元を決めた ${owner.size} 個の決まりは、それぞれ 1 か所だけにある`)
