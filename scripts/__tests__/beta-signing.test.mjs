// Runs the android-build job's steps from .github/workflows/ci.yml, as wired
// there (the steps call scripts/ci/*.sh), with a key made the way
// docs/android-beta-today.md says. An owner copies the secrets out of the
// guide's files by hand, so the signing step has to take what such a copy
// carries (a line break at the end, CRLF) and still sign.
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { execFileSync, spawnSync } from 'node:child_process';
import { chmodSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { after, before, test } from 'node:test';
import { flutterArgs, readRepoFile, runJob, stubTools } from './workflow-steps.mjs';

const scratch = mkdtempSync(join(tmpdir(), 'veil-beta-signing-'));
after(() => rmSync(scratch, { recursive: true, force: true }));

const guide = readRepoFile('docs/android-beta-today.md');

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

// Steps of ci.yml's android-build job, run as that job runs them.
const androidBuild = (steps, options) =>
  runJob({ scratch, file: '.github/workflows/ci.yml', job: 'android-build', steps, ...options });

const signing = (secrets) =>
  androidBuild(['Beta signing key'], {
    secrets,
    outputs: { target: { outputs: { mode: 'profile', server: 'veil.example.com' } } },
  });

const SECRETS = () => ({
  VEIL_BETA_KEYSTORE_BASE64: keystoreBase64,
  VEIL_BETA_KEYSTORE_PASSWORD: PASSWORD,
  VEIL_BETA_KEY_ALIAS: ALIAS,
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
  const run = signing(SECRETS());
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
      VEIL_BETA_KEYSTORE_BASE64: `${keystoreBase64}${end}`,
      VEIL_BETA_KEYSTORE_PASSWORD: `${PASSWORD}${end}`,
      VEIL_BETA_KEY_ALIAS: `${ALIAS}${end}`,
      VEIL_BETA_KEY_PASSWORD: `${PASSWORD}${end}`,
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
  const run = signing({ ...SECRETS(), VEIL_BETA_KEYSTORE_PASSWORD: `${PASSWORD}x` });
  assert.equal(run.status, 1);
  assert.match(run.log, /::error::The beta keystore did not open/);
  assert.match(run.log, /veil-beta-key-password\.txt/);
  assert.ok(!run.log.includes(PASSWORD));
});

test('text that is not base64 names the file the guide makes', () => {
  const run = signing({ ...SECRETS(), VEIL_BETA_KEYSTORE_BASE64: 'not base64 at all!' });
  assert.equal(run.status, 1);
  assert.match(run.log, /::error::VEIL_BETA_KEYSTORE_BASE64 .*veil-beta-key\.txt/);
});

// "Check the APK" with stand-ins for the SDK's aapt2 and apksigner that print
// what the real ones print for a profile APK signed with `signer`.
const checkApk = (signed, certificate, signer) =>
  androidBuild(['Check the APK'], {
    outputs: {
      target: { outputs: { mode: 'profile' } },
      signing: { outputs: { signed, certificate } },
    },
    prepare: (_, dir) => {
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
  });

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

// The testers' APK and VEIL_BETA_TLS_PINS: "Choose the server the APK talks
// to" and "Build APK", with a stand-in flutter that records its arguments.
const API = 'https://veil.example.com/v1';
const REALTIME = 'https://veil.example.com';
const PIN = `spki:${Buffer.alloc(32, 7).toString('base64')}`;

const buildApk = (vars) =>
  androidBuild(['Choose the server the APK talks to', 'Build APK'], {
    vars,
    prepare: (_, dir) => ({ PATH: `${stubTools(dir)}:${process.env.PATH}` }),
  });

test('a pin in VEIL_BETA_TLS_PINS reaches the profile APK as VEIL_TLS_PINS', () => {
  const run = buildApk({
    VEIL_BETA_API_BASE_URL: API,
    VEIL_BETA_REALTIME_URL: REALTIME,
    VEIL_BETA_TLS_PINS: ` ${PIN}\n`,
  });
  assert.equal(run.status, 0, run.log);
  assert.deepEqual(flutterArgs(run.dir), [
    'build',
    'apk',
    '--profile',
    `--dart-define=VEIL_API_BASE_URL=${API}`,
    `--dart-define=VEIL_REALTIME_URL=${REALTIME}`,
    `--dart-define=VEIL_TLS_PINS=${PIN}`,
  ]);
});

test('without VEIL_BETA_TLS_PINS the profile APK is built as before', () => {
  const run = buildApk({ VEIL_BETA_API_BASE_URL: API, VEIL_BETA_REALTIME_URL: REALTIME });
  assert.equal(run.status, 0, run.log);
  assert.deepEqual(flutterArgs(run.dir), [
    'build',
    'apk',
    '--profile',
    `--dart-define=VEIL_API_BASE_URL=${API}`,
    `--dart-define=VEIL_REALTIME_URL=${REALTIME}`,
  ]);
  assert.match(run.log, /No TLS pin/);
});

test('a malformed pin stops the APK build before flutter runs', () => {
  const run = buildApk({
    VEIL_BETA_API_BASE_URL: API,
    VEIL_BETA_REALTIME_URL: REALTIME,
    VEIL_BETA_TLS_PINS: 'sha256/abc',
  });
  assert.equal(run.status, 1);
  assert.equal(run.failed, 'Choose the server the APK talks to');
  assert.match(run.log, /::error::VEIL_BETA_TLS_PINS: pin 1 of 1 does not start with spki:/);
  assert.equal(flutterArgs(run.dir), null);
});

test('a pin with a quick tunnel address stops the APK build', () => {
  const run = buildApk({
    VEIL_BETA_API_BASE_URL: 'https://a-b-c.trycloudflare.com/v1',
    VEIL_BETA_REALTIME_URL: 'https://a-b-c.trycloudflare.com',
    VEIL_BETA_TLS_PINS: PIN,
  });
  assert.equal(run.status, 1);
  assert.match(run.log, /::error::A TLS pin cannot work with a trycloudflare\.com address/);
});

test('a pin with no server leaves the debug build for localhost alone', () => {
  const run = buildApk({ VEIL_BETA_TLS_PINS: PIN });
  assert.equal(run.status, 0, run.log);
  assert.deepEqual(flutterArgs(run.dir), ['build', 'apk', '--debug']);
  assert.match(
    run.log,
    /VEIL_BETA_TLS_PINS is set, but a debug build for localhost does not use it/,
  );
});
