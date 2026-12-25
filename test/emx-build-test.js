// The launcher must bootstrap from a bare checkout without importing the CLI.
'use strict';
const assert = require('node:assert/strict');
const { execFile } = require('node:child_process');
const fs = require('node:fs');
const os = require('node:os');
const { join } = require('node:path');
const test = require('node:test');
const exec = require('node:util').promisify(execFile);

function fixture(t) {
  const dir = fs.mkdtempSync(join(os.tmpdir(), 'emx bootstrap '));
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const bin = join(dir, 'bin'), root = join(dir, 'emx');
  fs.mkdirSync(bin);
  fs.mkdirSync(join(root, 'daemon'), { recursive: true });
  fs.copyFileSync(join(__dirname, '../bin/emx'), join(bin, 'emx'));
  for (const name of ['config.json', 'package.json', 'package-lock.json', 'tsconfig.json', 'tsconfig.build.json']) {
    fs.writeFileSync(join(root, name), '{}');
  }
  fs.writeFileSync(join(root, 'daemon/main.ts'), '');
  fs.writeFileSync(join(bin, 'npm'), `#!/bin/sh
set -eu
test "$1" = ci
echo install >> events
if test -f fail; then exit 9; fi
mkdir -p node_modules/.bin
cp ../bin/tsc node_modules/.bin/tsc
`, { mode: 0o755 });
  fs.writeFileSync(join(bin, 'tsc'), `#!/bin/sh
set -eu
test "$3" = --outDir
echo compile >> "$4/../events"
mkdir "$4/cli" "$4/daemon"
echo 'throw Error("unexpected CLI import")' > "$4/cli/main.js"
touch "$4/daemon/main.js"
`, { mode: 0o755 });
  const run = (...args) => exec(process.execPath, [join(bin, 'emx'), ...args], {
    cwd: dir, env: { ...process.env, PATH: `${bin}:/usr/bin:/bin` }, timeout: 10000,
  });
  return {
    root, run,
    doctor: async () => JSON.parse((await run('doctor', '--json')).stdout),
    events: () => fs.readFileSync(join(root, 'events'), 'utf8').trim().split('\n'),
  };
}

test('doctor and build are independent of CLI imports; only --install permits npm', async (t) => {
  const { root, run, doctor, events } = fixture(t);
  assert.deepEqual(await doctor(), { built: false, dependencies: false });
  await assert.rejects(run('build'), /build --install/);
  await assert.rejects(run('build', '--install', '--bad'), /Usage/);
  assert.ok(!fs.existsSync(join(root, 'events')));
  await Promise.all([run('build', '--install'), run('build', '--install')]);
  assert.deepEqual(await doctor(), { built: true, dependencies: true });
  await run('build');
  await run('build', '--install', '--force');
  assert.deepEqual(events(), ['install', 'compile', 'compile']);
  fs.unlinkSync(join(root, 'dist/cli/main.js'));
  assert.deepEqual(await doctor(), { built: false, dependencies: true });
  await run('build');
  fs.rmSync(join(root, 'node_modules'), { recursive: true });
  assert.deepEqual(await doctor(), { built: true, dependencies: false });
  await run('build', '--install');
  assert.deepEqual(events().slice(3), ['compile', 'install']);
});

test('lock changes require a fresh install; failed npm releases the lock and keeps dist', async (t) => {
  const { root, run, doctor, events } = fixture(t);
  await run('build', '--install');
  const previous = fs.readlinkSync(join(root, 'dist'));
  fs.writeFileSync(join(root, 'package-lock.json'), '{"version":"2"}');
  assert.deepEqual(await doctor(), { built: false, dependencies: false });
  await assert.rejects(run('build', '--force'), /build --install/);
  fs.writeFileSync(join(root, 'fail'), '');
  await assert.rejects(run('build', '--install'), /npm ci failed/);
  assert.ok(!fs.existsSync(join(root, '.dist-lock')));
  assert.equal(fs.readlinkSync(join(root, 'dist')), previous);
  fs.unlinkSync(join(root, 'fail'));
  await run('build', '--install');
  assert.deepEqual(await doctor(), { built: true, dependencies: true });
  assert.deepEqual(events(), ['install', 'compile', 'install', 'install', 'compile']);
});
