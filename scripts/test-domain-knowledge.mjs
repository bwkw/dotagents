// 業務知識のスキル（x-domain-*）の国別ファイルが同じ軸をそろえ、確かめた事実に出典があり、参照先が実在することを確かめる。
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';

const skills = process.argv[2] ?? path.join(import.meta.dirname, '../skills');
const rows = (text) => [...text.matchAll(/^\| ([A-Z]\d+ [^|]+?) \|(.*)\|$/gm)];

function check(name) {
  const read = (file) => fs.readFileSync(path.join(skills, name, file), 'utf8');
  assert.equal(
    fs.realpathSync(path.join(skills, name, 'reference/domain-knowledge.md')),
    fs.realpathSync(path.join(skills, '_shared/domain-knowledge.md')),
    `${name}: 共通の決まりへのリンクが無い`,
  );

  const axes = rows(read('reference/design-axes.md')).map((row) => row[1]);
  const ids = new Set(axes.map((axis) => axis.split(' ')[0]));
  assert(axes.length > 0 && ids.size === axes.length, `${name}: 軸が無いか、ID が重複している`);
  const idPattern = new RegExp(`\\b[${[...new Set([...ids].map((id) => id[0]))].join('')}]\\d+\\b`, 'g');

  const countries = fs.readdirSync(path.join(skills, name, 'reference/countries')).filter((f) => f.endsWith('.md'));
  assert(countries.length > 0, `${name}: 国のファイルが無い`);
  const listed = read('reference/domain-knowledge.md').split('\n').find((line) => line.includes('countries/<国コード>.md')) ?? '';
  for (const file of countries) {
    const at = `${name}/${file}`;
    const text = read(`reference/countries/${file}`);
    assert(new RegExp(`\\b${file.slice(0, -3)}\\b`).test(listed), `${at}: domain-knowledge.md に国コードが無い`);
    assert.match(text, /確認日: \d{4}-\d{2}-\d{2}/, at);
    assert(text.includes('専門家の確認: '), `${at}: 専門家の確認が無い`);
    const found = rows(text);
    assert.deepEqual(found.map((row) => row[1]), axes, `${at}: 軸がそろっていない`);
    for (const [, axis, rest] of found) {
      const cells = rest.split('|').map((cell) => cell.trim());
      assert.equal(cells.length, 3, `${at} ${axis}: 列の数`);
      const [, source, marked] = cells;
      const confidence = marked.replace(/（\d{4}-\d{2}-\d{2}）$/, ''); // 1 行だけ確かめた日
      assert(['原文', '公的訳', '公的解説', '二次', '未確認'].includes(confidence), `${at} ${axis}: 確度「${marked}」`);
      if (confidence === '未確認') continue;
      assert(source.includes('](https://'), `${at} ${axis}: 出典が無い`);
      assert.doesNotMatch(rest, /調べていない|読んでいない|確かめていない/, `${at} ${axis}: 未調査が混ざっている`);
    }
  }

  for (const file of ['reference/design-axes.md', 'reference/cases.md', ...countries.map((f) => `reference/countries/${f}`)]) {
    for (const [id] of read(file).replace(/\]\([^)]*\)/g, ']').matchAll(idPattern)) assert(ids.has(id), `${name}/${file}: 軸 ${id} が無い`);
  }
  console.log(`✓ ${name}: ${countries.length} ファイルが ${axes.length} 軸をそろえている`);
}

const names = fs.readdirSync(skills).filter((f) => f.startsWith('x-domain-'));
assert(names.length > 0, '業務知識のスキルが無い');
names.forEach(check);
