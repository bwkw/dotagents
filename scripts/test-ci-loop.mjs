// 一時リポジトリのコミット間を比較し、CI がループ検査を省略できる差分を確かめる。
import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, renameSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';

const root = mkdtempSync(join(tmpdir(), 'dotagents-ci-loop-'));
const repo = join(root, 'repo');
const checker = join(import.meta.dirname, 'lib/pr-templates-only.sh');
const template = '.github/PULL_REQUEST_TEMPLATE.md';
const reference = 'skills/da-pr/reference/pr-template.md';
const env = Object.fromEntries(Object.entries(process.env).filter(([key]) => !key.startsWith('GIT_')));
Object.assign(env, { GIT_CONFIG_GLOBAL: '/dev/null', GIT_CONFIG_NOSYSTEM: '1' });
function git(...args) {
  return execFileSync('git', args, { cwd: repo, env, encoding: 'utf8' }).trim();
}
function write(file, value) {
  mkdirSync(dirname(join(repo, file)), { recursive: true });
  writeFileSync(join(repo, file), value);
}
function commit() {
  git('add', '-A');
  git('commit', '-qm', '検証');
  return git('rev-parse', 'HEAD');
}
function check(label, base, expected, cwd = repo) {
  const result = spawnSync('bash', [checker, base], { cwd, env, encoding: 'utf8' });
  assert.equal(result.status, expected, label + '\n' + result.stderr);
  console.log('✓ ' + label);
}

try {
  mkdirSync(repo);
  git('init', '-q');
  git('config', 'user.name', 'CI');
  git('config', 'user.email', 'ci@example.invalid');
  write('README.md', '説明');
  const initial = commit();
  write(template, 'テンプレート');
  const first = commit();
  check('PR テンプレート単独', initial, 0);
  write(reference, '本文テンプレート');
  const templates = commit();
  check('da-pr のテンプレート単独', first, 0);
  check('複数コミットで両方のテンプレートを変更', initial, 0);
  const shallow = join(root, 'shallow');
  git('clone', '-q', '--depth=2', 'file://' + repo, shallow);
  check('浅い checkout にない push 前のコミットも比較する', initial, 0, shallow);
  check('差分なし', git('rev-parse', 'HEAD'), 1);
  check('比較元がない初回 push', '0'.repeat(40), 1);
  check('比較元を取得できない', '1'.repeat(40), 1);

  write('README.md', '更新');
  commit();
  write(template, '追記');
  commit();
  check('最後のコミットだけがテンプレートでも PR 全体を検査する', templates, 1);
  git('checkout', '-qb', 'rename', initial);
  mkdirSync(dirname(join(repo, template)), { recursive: true });
  renameSync(join(repo, 'README.md'), join(repo, template));
  commit();
  check('対象外ファイルをテンプレートに改名', initial, 1);

  git('checkout', '-qb', 'base', initial);
  write('README.md', '先に main で入った変更');
  const advancedBase = commit();
  git('merge', '-q', '--no-edit', templates);
  check('進んだ base と PR のマージ結果を比較する', advancedBase, 0);
} finally {
  rmSync(root, { recursive: true, force: true });
}
