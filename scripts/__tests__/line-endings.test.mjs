// A Windows checkout (Git for Windows defaults to core.autocrlf=true) once
// gave the API image a CRLF docker-entrypoint.sh. The kernel then looked for
// "/bin/sh\r", the container exited with "./docker-entrypoint.sh: not found"
// and restarted forever. These tests replay that checkout and that image step.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { chmodSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { after, test } from 'node:test';
import { fileURLToPath } from 'node:url';

const repoRoot = fileURLToPath(new URL('../..', import.meta.url));
const scratch = mkdtempSync(join(tmpdir(), 'veil-line-endings-'));
after(() => rmSync(scratch, { recursive: true, force: true }));

const git = (...args) =>
  execFileSync('git', args, { cwd: repoRoot, encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] });

const inGitCheckout = (() => {
  try {
    return git('rev-parse', '--is-inside-work-tree').trim() === 'true';
  } catch {
    return false;
  }
})();

test(
  'a Windows checkout keeps the files containers read at LF',
  { skip: !inGitCheckout && 'not a git checkout' },
  () => {
    const paths = [
      ...git('ls-files', '--', '*.sh').split('\n').filter(Boolean),
      'apps/api/Dockerfile',
      'infra/caddy/Caddyfile',
      'docker-compose.prod.yml',
      'docker-compose.demo.yml',
      'infra/docker/docker-compose.yml',
      '.env.example',
      '.env.beta.example',
      '.env.prod.example',
    ];
    assert.ok(paths.includes('apps/api/docker-entrypoint.sh'));
    const out = join(scratch, 'windows-checkout');
    // What Git for Windows does with its defaults: core.autocrlf=true.
    git(
      '-c',
      'core.autocrlf=true',
      '-c',
      'core.eol=crlf',
      'checkout-index',
      `--prefix=${out}/`,
      '--',
      ...paths,
    );
    const crlf = paths.filter((path) => readFileSync(join(out, path), 'utf8').includes('\r'));
    assert.deepEqual(crlf, [], `checked out with CRLF: ${crlf.join(', ')}`);
  },
);

test(
  "the API image's step makes a CRLF docker-entrypoint.sh runnable",
  { skip: process.platform !== 'linux' && 'needs GNU or BusyBox sed' },
  () => {
    const dockerfile = readFileSync(join(repoRoot, 'apps/api/Dockerfile'), 'utf8');
    const steps = [...dockerfile.matchAll(/^RUN (.*docker-entrypoint\.sh.*)$/gm)].map(
      (match) => match[1],
    );
    assert.equal(steps.length, 1, 'one RUN step prepares docker-entrypoint.sh');

    const dir = join(scratch, 'image');
    const log = join(dir, 'calls.log');
    mkdirSync(join(dir, 'bin'), { recursive: true });
    mkdirSync(join(dir, 'node_modules/.bin'), { recursive: true });
    writeFileSync(log, '');
    const stub = (path, name) => {
      writeFileSync(path, `#!/bin/sh\necho "${name} $*" >> "${log}"\n`);
      chmodSync(path, 0o755);
    };
    stub(join(dir, 'bin/node'), 'node');
    stub(join(dir, 'bin/pnpm'), 'pnpm');
    stub(join(dir, 'node_modules/.bin/prisma'), 'prisma');

    const entrypoint = join(dir, 'docker-entrypoint.sh');
    const lf = readFileSync(join(repoRoot, 'apps/api/docker-entrypoint.sh'), 'utf8');
    writeFileSync(entrypoint, lf.replace(/\r?\n/g, '\r\n'));
    chmodSync(entrypoint, 0o755);
    const run = () =>
      execFileSync('./docker-entrypoint.sh', [], {
        cwd: dir,
        env: { PATH: `${join(dir, 'bin')}:/usr/bin:/bin` },
        stdio: 'pipe',
      });

    // The symptom: the interpreter "/bin/sh\r" does not exist.
    assert.throws(run, { code: 'ENOENT' });

    execFileSync('sh', ['-c', steps[0]], { cwd: dir, stdio: 'pipe' });
    run();
    assert.deepEqual(readFileSync(log, 'utf8').split('\n').filter(Boolean), [
      'node dist/preflight.js',
      'prisma migrate deploy --schema prisma/schema.prisma',
      'pnpm start',
    ]);
  },
);
