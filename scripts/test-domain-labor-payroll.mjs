// 国別ファイルが同じ軸をそろえ、確かめた事実に出典があり、参照先が実在することを確かめる。
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';

const root = process.argv[2] ?? path.join(import.meta.dirname, '../skills/x-domain-labor-payroll');
const read = (file) => fs.readFileSync(path.join(root, file), 'utf8');
const rows = (text) => [...text.matchAll(/^\| ((?:[AP]\d+|R\d+) [^|]+?) \|(.*)\|$/gm)];

const skill = read('SKILL.md');
const axes = rows(read('reference/design-axes.md')).map((row) => row[1]);
const ids = new Set(axes.map((name) => name.split(' ')[0]));
assert(axes.length > 0 && ids.size === axes.length, '軸が無いか、ID が重複している');

const countries = fs.readdirSync(path.join(root, 'reference/countries')).filter((f) => f.endsWith('.md'));
assert(countries.length > 0, '国のファイルが無い');
for (const file of countries) {
  const text = read(`reference/countries/${file}`);
  const code = file.slice(0, -3);
  const listed = skill.split('\n').find((line) => line.includes('countries/<国コード>.md'));
  assert(listed && new RegExp(`\\b${code}\\b`).test(listed), `${file}: SKILL.md の表に国コードが無い`);
  assert.match(text, /確認日: \d{4}-\d{2}-\d{2}/, file);
  assert(text.includes('専門家の確認: '), `${file}: 専門家の確認が無い`);
  const found = rows(text);
  assert.deepEqual(found.map((row) => row[1]), axes, `${file}: 軸がそろっていない`);
  for (const [, name, rest] of found) {
    const cells = rest.split('|').map((cell) => cell.trim());
    assert.equal(cells.length, 3, `${file} ${name}: 列の数`);
    const [, source, confidence] = cells;
    assert(['原文', '公的訳', '公的解説', '二次', '未確認'].includes(confidence), `${file} ${name}: 確度「${confidence}」`);
    if (confidence === '未確認') continue;
    assert(source.includes('](https://'), `${file} ${name}: 出典が無い`);
    assert.doesNotMatch(rest, /調べていない|読んでいない|確かめていない/, `${file} ${name}: 未調査が混ざっている`);
  }
}

for (const file of ['SKILL.md', 'reference/design-axes.md', 'reference/cases.md', ...countries.map((f) => `reference/countries/${f}`)]) {
  for (const [id] of read(file).matchAll(/\b[APR]\d+\b/g)) assert(ids.has(id), `${file}: 軸 ${id} が無い`);
}
console.log(`✓ ${countries.length} ファイルが ${axes.length} 軸をそろえている`);
