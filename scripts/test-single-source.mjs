// 写しの検査が、落ちるべき時に落ち、参照と印つきの写しは通すことを確かめる。
import assert from 'node:assert/strict'
import { execFileSync, spawnSync } from 'node:child_process'
import { mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { dirname, join } from 'node:path'
import { test } from 'node:test'
import { fileURLToPath } from 'node:url'

const script = join(dirname(fileURLToPath(import.meta.url)), 'check-single-source.mjs')
const check = (docs) => {
  const root = mkdtempSync(join(tmpdir(), 'single-source-'))
  try {
    execFileSync('git', ['init', '-q', root])
    for (const [path, text] of Object.entries(docs)) {
      mkdirSync(dirname(join(root, path)), { recursive: true })
      writeFileSync(join(root, path), text)
    }
    const { status, stdout, stderr } = spawnSync(process.execPath, [script, root], { encoding: 'utf8', maxBuffer: 1 << 26 })
    return { status, out: stdout + stderr }
  } finally {
    rmSync(root, { recursive: true, force: true })
  }
}
const rule = '送信の応答が返らない時は、同じ番号で問い合わせてから再送するかを決める。'

test('参照だけなら通る', () => {
  const r = check({ 'skills/a/SKILL.md': rule, 'skills/b/SKILL.md': '再送の決め方は `a` にある。' })
  assert.equal(r.status, 0, r.out)
})
test('少し変えた写しで落ち、両方の場所を示す', () => {
  const r = check({ 'skills/a/SKILL.md': rule, 'agents/b.md': `\n- **${rule.replace('決める', '判断する')}**` })
  assert.equal(r.status, 1)
  assert.match(r.out, /写し: agents\/b\.md:2 と skills\/a\/SKILL\.md:1/)
})
test('定義元以外で語句を使うと落ちる。短い語句も、表の中も見る', () => {
  const r = check({ 'skills/a/SKILL.md': '上限は 1,000 行 <!-- dotagents:owns 1,000 行 -->', 'skills/b/SKILL.md': '| **1,000 行**超 | 分ける |' })
  assert.equal(r.status, 1)
  assert.match(r.out, /定義元以外での使用: 「1,000 行」.*skills\/b\/SKILL\.md:1/)
})
test('定義元が 2 つあると落ちる', () => {
  const r = check({ 'skills/a/SKILL.md': '上限 <!-- dotagents:owns 80 行 -->', 'skills/b/SKILL.md': '別の上限 <!-- dotagents:owns 80 行 -->' })
  assert.equal(r.status, 1)
  assert.match(r.out, /定義元が 2 つ/)
})
test('印つきの写しは、一字一句同じなら通り、ずれると落ちる', () => {
  const line = `${rule} <!-- dotagents:copy resend -->`
  assert.equal(check({ 'skills/a/SKILL.md': line, 'agents/b.md': line }).status, 0)
  const r = check({ 'skills/a/SKILL.md': line, 'agents/b.md': line.replace('決める', '判断する') })
  assert.equal(r.status, 1)
  assert.match(r.out, /写しがずれている: resend/)
  assert.equal(check({ 'skills/a/SKILL.md': line }).status, 1)
})
test('印の書き方の説明は、印として扱わない', () => {
  const r = check({ 'AGENTS.md': '`<!-- dotagents:copy 名前 -->` か `<!-- dotagents:owns 語句 -->` を付ける。', 'skills/a/SKILL.md': 'この語句は使ってよい。' })
  assert.equal(r.status, 0, r.out)
})
test('違反が多くても、パイプの容量で切れずに最後まで出す', () => {
  const many = Array.from({ length: 60 }, (_, i) => `規則その${i}では、利用者が画面で選んだ対象${i}だけを送信の対象にする。`).join('\n')
  const r = check({ 'skills/a/SKILL.md': many, 'skills/b/SKILL.md': many })
  assert.equal(r.status, 1)
  assert.ok(r.out.length > 1 << 17)
  assert.match(r.out, /✗ \d+ 件。/)
})
