// Runs the android-build job's "Beta signing key" and "Check the APK" steps
// from .github/workflows/ci.yml, as written there, with a key made the way
// docs/android-beta-today.md says. An owner copies the secrets out of the
// guide's files by hand, so the step has to take what such a copy carries
// (a line break at the end, CRLF) and still sign.
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { execFileSync, spawnSync } from 'node:child_process';
import { chmodSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { after, before, test } from 'node:test';
import { fileURLToPath } from 'node:url';

const repoRoot = fileURLToPath(new URL('../..', import.meta.url));
const scratch = mkdtempSync(join(tmpdir(), 'veil-beta-signing-'));
after(() => rmSync(scratch, { recursive: true, force: true }));

const ci = readFileSync(join(repoRoot, '.github/workflows/ci.yml'), 'utf8');
const guide = readFileSync(join(repoRoot, 'docs/android-beta-today.md'), 'utf8');

// The `run: |` block of the step with this name, without its indentation.
function stepScript(name) {
  const lines = ci.split('\n');
  const start = lines.findIndex((line) => line.trim() === `- name: ${name}`);
  assert.notEqual(start, -1, `ci.yml has a step named ${name}`);
  const stepIndent = lines[start].indexOf('-');
  let i = start + 1;
  while (i < lines.length && !/^\s*run: \|\s*$/.test(lines[i])) {
    assert.ok(lines[i].search(/\S/) > stepIndent, `${name} has a run block`);
    i += 1;
  }
  const runIndent = lines[i].search(/\S/);
  const body = [];
  for (i += 1; i < lines.length; i += 1) {
    const line = lines[i];
    if (line.trim() !== '' && line.search(/\S/) <= runIndent) break;
    body.push(line);
  }
  const indent = Math.min(...body.filter((l) => l.trim()).map((l) => l.search(/\S/)));
  return `${body.map((l) => l.slice(indent)).join('\n')}\n`;
}

const hasKeytool = spawnSync('keytool', ['-help'], { stdio: 'ignore' }).status === 0;
const PASSWORD = 'a5f0c3d9e1b2a4c6d8e0f1a3b5c7d9e1f2a4b6c8d0e1f3a5';
const ALIAS = 'veil-beta';
let keystoreBase64 = '';
let certificateSha256 = '';

before(() => {
  if (!hasKeytool) return;
  const keystore = join(scratch, 'k.p12');
  execFileSync(
    'keytool',
    [
      '-genkeypair',
      '-keystore',
      keystore,
      '-storetype',
      'PKCS12',
      '-storepass:env',
      'VEIL_BETA_PASSWORD',
      '-alias',
      ALIAS,
      '-keyalg',
      'RSA',
      '-keysize',
      '2048',
      '-validity',
      '10000',
      '-dname',
      'CN=Veil private beta',
    ],
    { env: { ...process.env, VEIL_BETA_PASSWORD: PASSWORD }, stdio: 'pipe' },
  );
  // Wrapped at 76 columns with LF, as `base64` without -w0 writes it.
  keystoreBase64 = readFileSync(keystore).toString('base64').replace(/.{76}/g, '$&\n');
  const der = execFileSync(
    'keytool',
    ['-exportcert', '-keystore', keystore, '-storepass:env', 'P', '-alias', ALIAS],
    { env: { ...process.env, P: PASSWORD }, stdio: ['ignore', 'pipe', 'pipe'] },
  );
  certificateSha256 = createHash('sha256').update(der).digest('hex');
});

let runs = 0;
// Runs a step the way GitHub runs `run:` on Linux, in a fresh checkout-like
// directory, and returns its exit status, log and outputs.
function runStep(name, env, prepare = () => {}) {
  runs += 1;
  const dir = join(scratch, `run-${runs}`);
  const workspace = join(dir, 'workspace');
  mkdirSync(join(workspace, 'apps/mobile/android'), { recursive: true });
  mkdirSync(join(dir, 'temp'));
  const script = join(dir, 'step.sh');
  writeFileSync(script, stepScript(name));
  const output = join(dir, 'output');
  writeFileSync(output, '');
  const extra = prepare(workspace, dir) ?? {};
  const result = spawnSync('bash', ['--noprofile', '--norc', '-eo', 'pipefail', script], {
    cwd: workspace,
    encoding: 'utf8',
    env: {
      PATH: process.env.PATH,
      HOME: process.env.HOME ?? dir,
      RUNNER_TEMP: join(dir, 'temp'),
      GITHUB_OUTPUT: output,
      GITHUB_RUN_NUMBER: '42',
      ...env,
      ...extra,
    },
  });
  const outputs = Object.fromEntries(
    readFileSync(output, 'utf8')
      .split('\n')
      .filter(Boolean)
      .map((line) => [line.slice(0, line.indexOf('=')), line.slice(line.indexOf('=') + 1)]),
  );
  return { status: result.status, log: `${result.stdout}${result.stderr}`, outputs, workspace };
}

const signing = (secrets) =>
  runStep('Beta signing key', {
    MODE: 'profile',
    SERVER: 'veil.example.com',
    EVENT: 'workflow_dispatch',
    ...secrets,
  });

const keytoolOnly = { skip: !hasKeytool && 'keytool is not installed' };

test("the guide's password file holds the password and nothing after it", () => {
  const command = guide
    .split('\n')
    .map((line) => line.trim())
    .find((line) => /> *veil-beta-key-password\.txt$/.test(line));
  assert.ok(command, 'the guide writes veil-beta-key-password.txt');
  const dir = join(scratch, 'guide');
  mkdirSync(dir);
  execFileSync('sh', ['-c', command], {
    cwd: dir,
    env: { PATH: process.env.PATH, VEIL_BETA_PASSWORD: PASSWORD },
  });
  assert.equal(readFileSync(join(dir, 'veil-beta-key-password.txt'), 'utf8'), PASSWORD);
});

test('the beta key signs with the secrets exactly as made', keytoolOnly, () => {
  const run = signing({
    KEYSTORE_BASE64: keystoreBase64,
    KEYSTORE_PASSWORD: PASSWORD,
    KEY_ALIAS: ALIAS,
  });
  assert.equal(run.status, 0, run.log);
  assert.equal(run.outputs.signed, 'true');
  assert.equal(run.outputs.artifact, 'veil-android-profile-veil.example.com');
  assert.equal(run.outputs.certificate, certificateSha256);
});

for (const [label, end] of [
  ['a line break', '\n'],
  ['a Windows line break', '\r\n'],
]) {
  test(`secrets pasted with ${label} at the end still sign`, keytoolOnly, () => {
    const run = signing({
      KEYSTORE_BASE64: `${keystoreBase64}${end}`,
      KEYSTORE_PASSWORD: `${PASSWORD}${end}`,
      KEY_ALIAS: `${ALIAS}${end}`,
      KEY_PASSWORD: `${PASSWORD}${end}`,
    });
    assert.equal(run.status, 0, run.log);
    assert.equal(run.outputs.signed, 'true');
    const properties = readFileSync(
      join(run.workspace, 'apps/mobile/android/keystore.properties'),
      'utf8',
    );
    assert.match(properties, new RegExp(`^storePassword=${PASSWORD}$`, 'm'));
    assert.match(properties, new RegExp(`^keyPassword=${PASSWORD}$`, 'm'));
    assert.match(properties, new RegExp(`^keyAlias=${ALIAS}$`, 'm'));
    assert.doesNotMatch(properties, /\r/);
    assert.ok(!run.log.includes(PASSWORD), 'the log never shows the password');
  });
}

test('a wrong password still stops the build with a plain error', keytoolOnly, () => {
  const run = signing({
    KEYSTORE_BASE64: keystoreBase64,
    KEYSTORE_PASSWORD: `${PASSWORD}x`,
    KEY_ALIAS: ALIAS,
  });
  assert.equal(run.status, 1);
  assert.match(run.log, /::error::The beta keystore did not open/);
  assert.match(run.log, /veil-beta-key-password\.txt/);
  assert.ok(!run.log.includes(PASSWORD));
});

test('text that is not base64 names the file the guide makes', () => {
  const run = signing({
    KEYSTORE_BASE64: 'not base64 at all!',
    KEYSTORE_PASSWORD: PASSWORD,
    KEY_ALIAS: ALIAS,
  });
  assert.equal(run.status, 1);
  assert.match(run.log, /::error::VEIL_BETA_KEYSTORE_BASE64 .*veil-beta-key\.txt/);
});

// "Check the APK" with stand-ins for the SDK's aapt2 and apksigner that print
// what the real ones print for a profile APK signed with `signer`.
const checkApk = (signed, certificate, signer) =>
  runStep(
    'Check the APK',
    { MODE: 'profile', SIGNED: signed, CERTIFICATE: certificate },
    (_, dir) => {
      const tools = join(dir, 'sdk/build-tools/35.0.0');
      mkdirSync(tools, { recursive: true });
      const tool = (name, text) => {
        writeFileSync(join(tools, name), `#!/bin/sh\ncat <<'EOF'\n${text}\nEOF\n`);
        chmodSync(join(tools, name), 0o755);
      };
      tool('aapt2', "package: name='io.veil.mobile' versionCode='42' versionName='0.1.0'");
      tool(
        'apksigner',
        [
          'Signer #1 certificate DN: CN=Veil private beta',
          `Signer #1 certificate SHA-256 digest: ${signer}`,
          'Signer #1 certificate SHA-1 digest: 0000000000000000000000000000000000000000',
        ].join('\n'),
      );
      return { ANDROID_HOME: join(dir, 'sdk') };
    },
  );

const BETA = 'ab'.repeat(32);
const DEBUG = 'cd'.repeat(32);

test('a beta-key build whose APK carries another key fails', () => {
  const run = checkApk('true', BETA, DEBUG);
  assert.equal(run.status, 1, run.log);
  assert.match(run.log, /::error::The APK is not signed with the beta key/);
});

test('a beta-key build whose APK carries the beta key passes', () => {
  const run = checkApk('true', BETA, BETA.toUpperCase());
  assert.equal(run.status, 0, run.log);
});

test('a throwaway-key build is not compared with any key', () => {
  const run = checkApk('false', '', DEBUG);
  assert.equal(run.status, 0, run.log);
});
