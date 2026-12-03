// 2 つの作業ツリーで、片方の失敗をもう片方の status から観測する。
// --shared-key は一時コピーにだけ故障を入れる。同じテストが失敗するのが期待値。
// --linked-main は主作業ツリーと main という名前の linked worktree を、実装を変えずに調べる。
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';

const args = process.argv.slice(2);
assert.ok(args.length === 0 || (args.length === 1 && ['--shared-key', '--linked-main'].includes(args[0])),
  '使い方: node scripts/test-worktree-isolation.mjs [--shared-key | --linked-main]');
const root = join(import.meta.dirname, '..');
const scratch = mkdtempSync(join(tmpdir(), 'dotagents-worktree-'));
const repo = join(scratch, 'main');
const linked = ['A', 'B'].map(name => join(scratch, name));
const namedMain = join(scratch, 'linked', 'main');
const profiles = join(scratch, 'profiles');
const gate = join(scratch, 'scripts/gate.sh');
const hook = join(scratch, 'hooks/dotagents-verify-gate.sh');
const env = Object.fromEntries(Object.entries(process.env)
  .filter(([name]) => !name.startsWith('DOTAGENTS_') && !name.startsWith('GIT_')));
Object.assign(env, { DOTAGENTS_GATE_DIR: join(scratch, 'gate'), DOTAGENTS_PROFILES: profiles,
  GIT_CONFIG_GLOBAL: '/dev/null', GIT_CONFIG_NOSYSTEM: '1' });

function run(cwd, command, expectedExit = 0, input = '') {
  const result = spawnSync(command[0], command.slice(1), {
    cwd, env, input, encoding: 'utf8', timeout: 30_000,
  });
  if (result.error) throw result.error;
  assert.equal(result.status, expectedExit, result.stderr);
  return result.stdout;
}

function status(tree) {
  return JSON.parse(run(tree, ['bash', gate, 'status', '--json', tree]));
}

function checkIsolation(trees) {
  const counts = () => trees.map(tree => {
    const current = status(tree);
    assert.equal(current.armed, true, '両方の作業ツリーがゲートを継ぐ');
    return current.attempts.red ?? 0;
  });
  assert.deepEqual(counts(), [0, 0]);
  run(trees[0], ['bash', hook], 2, JSON.stringify({ cwd: trees[0], hook_event_name: 'Stop' }));
  assert.equal(readFileSync(join(trees[0], 'check-ran'), 'utf8'), 'ran\n');
  const observed = counts();
  console.log('一方だけを失敗させた後の試行回数', JSON.stringify(observed));
  assert.deepEqual(observed, [1, 0], 'B の試行回数を消費した');
}

try {
  for (const rel of ['scripts/gate.sh', 'hooks/dotagents-verify-gate.sh']) {
    let source = readFileSync(join(root, rel), 'utf8');
    if (args[0] === '--shared-key') {
      const start = /^gate_worktree_key\(\) \{[^\n]*$/gm;
      assert.equal([...source.matchAll(start)].length, 1, rel + ' に故障を入れる箇所');
      source = source.replace(start, "$&\n  printf 'A'\n  return 0");
    }
    const target = join(scratch, rel);
    mkdirSync(dirname(target), { recursive: true });
    writeFileSync(target, source);
  }
  mkdirSync(profiles);
  writeFileSync(join(profiles, 'fixture.json'), JSON.stringify({
    match: { remote: 'example/worktree-isolation' }, max_attempts: 3,
    checks: [{ id: 'red', cmd: 'echo ran > check-ran; false', gate: true, agent_may_run: true }],
  }));
  mkdirSync(repo);
  run(repo, ['git', 'init', '-q']);
  run(repo, ['git', '-c', 'user.name=検証', '-c', 'user.email=fixture@example.invalid',
    '-c', 'commit.gpgsign=false', 'commit', '-qm', '初期状態', '--allow-empty']);
  run(repo, ['git', 'remote', 'add', 'origin', 'https://example.invalid/example/worktree-isolation.git']);
  for (const tree of [...linked, namedMain]) run(repo, ['git', 'worktree', 'add', '-q', '--detach', tree]);
  run(repo, ['bash', gate, 'arm', repo]);
  if (args[0] !== '--linked-main') {
    const oldLinked = join(status(repo).dir, 'wt/B');
    mkdirSync(oldLinked, { recursive: true });
    writeFileSync(join(oldLinked, 'attempts.json'), '{"existing":2}');
    checkIsolation(linked);
    assert.equal(status(linked[1]).attempts.existing, 2, '帰属が明らかな旧記録は引き継ぐ');
    const lateOldState = join(status(repo).dir, 'wt/A');
    mkdirSync(lateOldState);
    writeFileSync(join(lateOldState, 'attempts.json'), '{"red":3}');
    assert.equal(status(linked[0]).attempts.red, 1, '更新中に旧 hook が書いても現行の回数を保持する');
  }
  if (args[0] !== '--shared-key') {
    checkIsolation([repo, namedMain]);
    const gateDir = status(repo).dir;
    const legacy = join(gateDir, 'wt/main');
    const files = {
      'attempts.json': '{"red":3}',
      'delegated.json': '{"old-check":"passed"}\n',
      VERDICT: 'old\nred\nred\n3\n1\nclaude\nfalse\n',
      'VERDICT.prev': 'earlier verdict\n',
    };
    mkdirSync(legacy, { recursive: true });
    for (const [name, data] of Object.entries(files)) writeFileSync(join(legacy, name), data);
    const checkLegacy = (tree) => {
      assert.equal(status(tree).legacy_unverified, legacy, '帰属不明の記録を明示');
      assert.match(run(tree, ['bash', gate, 'status', tree]), /未検証/);
      for (const [name, data] of Object.entries(files)) assert.equal(readFileSync(join(legacy, name), 'utf8'), data);
    };
    for (const tree of [repo, namedMain]) {
      checkLegacy(tree);
      assert.deepEqual(status(tree).recorded, []);
      assert.equal(status(tree).gave_up, false);
      run(tree, ['bash', gate, 'arm', tree]);
    }
    run(namedMain, ['bash', gate, 'record', 'new-check', namedMain]);
    assert.deepEqual(status(namedMain).recorded, ['new-check']);
    assert.deepEqual(status(repo).recorded, []);
    run(namedMain, ['bash', hook], 2, JSON.stringify({ cwd: namedMain, hook_event_name: 'Stop' }));
    assert.deepEqual([status(repo).attempts.red, status(namedMain).attempts.red], [1, 1]);
    writeFileSync(join(profiles, 'fixture.json'), JSON.stringify({
      match: { remote: 'example/worktree-isolation' },
      checks: [
        { id: 'green', cmd: 'true', gate: true, agent_may_run: true },
        { id: 'old-check', cmd: 'false', gate: true, agent_may_run: false, delegate_reason: '人が確認する' },
      ],
    }));
    const verify = (tree, code) => JSON.parse(run(tree, ['bash', gate, 'verify', '--json', tree], code));
    assert.equal(verify(repo, 1).kind, 'needs_human');
    assert.equal(verify(namedMain, 1).kind, 'needs_human');
    run(namedMain, ['bash', gate, 'record', 'old-check', namedMain]);
    assert.equal(verify(namedMain, 0).ok, true);
    assert.equal(verify(repo, 1).kind, 'needs_human');
    run(repo, ['bash', gate, 'disarm', repo]);
    checkLegacy(namedMain);
    run(namedMain, ['bash', gate, 'arm', namedMain]);
    checkLegacy(repo);
    assert.deepEqual(status(namedMain).attempts, {});
    assert.deepEqual(status(namedMain).recorded, []);
    run(namedMain, ['bash', gate, 'disarm', namedMain]);
    run(repo, ['git', 'worktree', 'remove', '--force', namedMain]);
    checkLegacy(repo);
    console.log('旧記録は解除・掛け直しの後も帰属未確認のまま保存');
  }
} finally {
  rmSync(scratch, { recursive: true, force: true });
}
