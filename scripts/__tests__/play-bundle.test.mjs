// Runs .github/workflows/play-bundle.yml's steps as that workflow wires them
// (the steps call scripts/ci/*.sh), and ci.yml's android-release-check job,
// with stand-ins for flutter and bundletool (workflow-steps.mjs). The stand-in
// flutter signs its bundle the way Gradle does, with the key the signing step
// wrote to keystore.properties, so the check step reads a real JAR signature.
//
// The pin cases are the mistakes an owner can make pasting VEIL_BETA_TLS_PINS
// into GitHub (docs/play-store-release.md): nothing, the wrong kind of pin, a
// cut-off pin, or a pin with spaces and line breaks around it.
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { execFileSync, spawnSync } from 'node:child_process';
import {
  cpSync,
  existsSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { after, before, test } from 'node:test';
import { flutterArgs, repoRoot, runJob, stubTools, workflowJob } from './workflow-steps.mjs';

const scratch = mkdtempSync(join(tmpdir(), 'veil-play-bundle-'));
after(() => rmSync(scratch, { recursive: true, force: true }));

const has = (tool, flag = '-help') => spawnSync(tool, [flag], { stdio: 'ignore' }).status === 0;
const hasKeytool = has('keytool');
const hasJarsigner =
  hasKeytool && has('jarsigner') && has('zip') && has('unzip') && has('readelf', '--version');
const keytoolOnly = { skip: !hasKeytool && 'keytool is not installed' };
const jarsignerOnly = {
  skip: !hasJarsigner && 'jarsigner, zip, unzip or readelf is not installed',
};

const PASSWORD = 'b6e1d4c0f2a3b5c7d9e1f0a2b4c6d8e0f1a3b5c7d9e2f4a6';
const ALIAS = 'veil-beta';
const API = 'https://veil.example.com/v1';
const REALTIME = 'https://veil.example.com';
const BUNDLE = 'apps/mobile/build/app/outputs/bundle/release/app-release.aab';

// Two pins in the form VEIL_TLS_PINS takes: 'spki:' or 'leaf:' and the
// base64 of a SHA-256.
const SPKI = `spki:${createHash('sha256').update('server key').digest('base64')}`;
const LEAF = `leaf:${createHash('sha256').update('server certificate').digest('base64')}`;

const keystores = {};
function makeKeystore(name) {
  const file = join(scratch, `${name}.p12`);
  execFileSync(
    'keytool',
    [
      '-genkeypair',
      '-keystore',
      file,
      '-storetype',
      'PKCS12',
      '-storepass:env',
      'P',
      '-alias',
      ALIAS,
      '-keyalg',
      'RSA',
      '-keysize',
      '2048',
      '-validity',
      '10000',
      '-dname',
      `CN=${name}`,
    ],
    { env: { ...process.env, P: PASSWORD }, stdio: 'pipe' },
  );
  const der = execFileSync(
    'keytool',
    ['-exportcert', '-keystore', file, '-storepass:env', 'P', '-alias', ALIAS],
    { env: { ...process.env, P: PASSWORD }, stdio: ['ignore', 'pipe', 'pipe'] },
  );
  return {
    file,
    base64: readFileSync(file).toString('base64'),
    certificate: createHash('sha256').update(der).digest('hex'),
  };
}

before(() => {
  if (!hasKeytool) return;
  keystores.beta = makeKeystore('Veil private beta');
  keystores.other = makeKeystore('Someone else');
});

const VARS = {
  VEIL_BETA_API_BASE_URL: API,
  VEIL_BETA_REALTIME_URL: REALTIME,
  VEIL_BETA_TLS_PINS: SPKI,
};
const SECRETS = () => ({
  VEIL_BETA_KEYSTORE_BASE64: keystores.beta.base64,
  VEIL_BETA_KEYSTORE_PASSWORD: PASSWORD,
  VEIL_BETA_KEY_ALIAS: ALIAS,
});

const playBundle = (steps, options) =>
  runJob({ scratch, file: '.github/workflows/play-bundle.yml', job: 'bundle', steps, ...options });

const ALL = ['Server and pin', 'Upload key', 'Build the bundle', 'Check the bundle'];
const withStubs = (extra = {}) => ({
  prepare: (_, dir) => ({ PATH: `${stubTools(dir)}:${process.env.PATH}`, ...extra }),
});

// A directory holding a copy of scripts/ci, to run one script in.
function scriptsWorkspace(prefix) {
  const dir = mkdtempSync(join(scratch, prefix));
  cpSync(join(repoRoot, 'scripts/ci'), join(dir, 'scripts/ci'), { recursive: true });
  return dir;
}

// "Server and pin" alone, with VEIL_BETA_TLS_PINS set to `pins`.
const pinStep = (pins) =>
  playBundle(['Server and pin'], { vars: { ...VARS, VEIL_BETA_TLS_PINS: pins } });

// --- The pin --------------------------------------------------------------

test('a good pin is passed on as it is', () => {
  const run = pinStep(SPKI);
  assert.equal(run.status, 0, run.log);
  assert.equal(run.outputs.mode, 'release');
  assert.equal(run.outputs.server, 'veil.example.com');
  assert.equal(run.outputs.pins, SPKI);
});

test('spaces and line breaks pasted around and between pins are dropped', () => {
  const run = pinStep(`  ${SPKI.slice(0, 20)}\n${SPKI.slice(20)} ,\r\n ${LEAF}\r\n,`);
  assert.equal(run.status, 0, run.log);
  assert.equal(run.outputs.pins, `${SPKI},${LEAF}`);
});

for (const [label, pins] of [
  ['unset', ''],
  ['only spaces, line breaks and commas', ' ,\n , \r\n'],
]) {
  test(`an empty pin (${label}) stops the Play build`, () => {
    const run = pinStep(pins);
    assert.equal(run.status, 1);
    assert.match(
      run.log,
      /::error::Set VEIL_BETA_TLS_PINS to the server's pin \(docs\/vps-beta\.md#get-the-tls-pin\)/,
    );
    assert.equal(run.outputs.mode, undefined, 'no build mode is chosen');
  });
}

for (const [label, pin] of [
  ['an HPKP-style sha256/ pin', `sha256/${SPKI.slice(5)}`],
  ['a pin-sha256= pin', `pin-sha256="${SPKI.slice(5)}"`],
  ['a pin with no prefix', SPKI.slice(5)],
  ['a pin with an upper-case prefix', `SPKI:${SPKI.slice(5)}`],
]) {
  test(`${label} stops the build, and the log does not show it`, () => {
    const run = pinStep(`${LEAF},${pin}`);
    assert.equal(run.status, 1);
    assert.match(
      run.log,
      /::error::VEIL_BETA_TLS_PINS: pin 2 of 2 does not start with spki: or leaf:\. Copy the pin again \(docs\/vps-beta\.md#get-the-tls-pin\)\./,
    );
    assert.ok(!run.log.includes(SPKI.slice(5)), 'the bad entry is not printed');
  });
}

for (const [label, pin] of [
  ['a SHA-1 (20 bytes)', `spki:${createHash('sha1').update('k').digest('base64')}`],
  ['a cut-off pin', SPKI.slice(0, -6)],
  ['a pin one character too long', `${SPKI.slice(0, -1)}A=`],
  ['a hex SHA-256', `spki:${createHash('sha256').update('k').digest('hex')}`],
  ['URL-safe base64', `spki:${'-_'.repeat(21)}A=`],
  ['base64 no decoder gives back', `spki:${'A'.repeat(42)}B=`],
]) {
  test(`${label} stops the build: it is not a SHA-256 in base64`, () => {
    const run = pinStep(pin);
    assert.equal(run.status, 1);
    assert.match(
      run.log,
      /::error::VEIL_BETA_TLS_PINS: pin 1 of 1 is not a SHA-256 in base64 \(44 characters ending in =\)\./,
    );
  });
}

test('a pin with a quick tunnel address stops the Play build', () => {
  const run = playBundle(['Server and pin'], {
    vars: {
      VEIL_BETA_API_BASE_URL: 'https://a-b-c.trycloudflare.com/v1',
      VEIL_BETA_REALTIME_URL: 'https://a-b-c.trycloudflare.com',
      VEIL_BETA_TLS_PINS: SPKI,
    },
  });
  assert.equal(run.status, 1);
  assert.match(run.log, /::error::A TLS pin cannot work with a trycloudflare\.com address/);
});

test('a Play build with no server set stops', () => {
  const run = playBundle(['Server and pin'], { vars: { VEIL_BETA_TLS_PINS: SPKI } });
  assert.equal(run.status, 1);
  assert.match(run.log, /::error::Set both VEIL_BETA_API_BASE_URL and VEIL_BETA_REALTIME_URL/);
});

// --- The upload key -------------------------------------------------------

test('without the beta key the Play build stops before anything is built', () => {
  const run = playBundle(ALL, { vars: VARS, ...withStubs() });
  assert.equal(run.status, 1);
  assert.equal(run.failed, 'Upload key');
  assert.match(
    run.log,
    /::error::The Play bundle is signed with the beta key, Google Play's upload key for Veil\./,
  );
  assert.equal(flutterArgs(run.dir), null, 'flutter never ran');
  assert.ok(!existsSync(join(run.workspace, 'apps/mobile/android/keystore.properties')));
});

for (const missing of [
  'VEIL_BETA_KEYSTORE_BASE64',
  'VEIL_BETA_KEYSTORE_PASSWORD',
  'VEIL_BETA_KEY_ALIAS',
]) {
  test(`without ${missing} the Play build stops`, keytoolOnly, () => {
    const run = playBundle(['Server and pin', 'Upload key'], {
      vars: VARS,
      secrets: { ...SECRETS(), [missing]: '' },
    });
    assert.equal(run.status, 1);
    assert.match(run.log, /::error::The Play bundle is signed with the beta key/);
    assert.ok(!run.log.includes(PASSWORD), 'the log never shows the password');
  });
}

test('the beta key signs the Play build and names the artifact', keytoolOnly, () => {
  const run = playBundle(['Server and pin', 'Upload key'], {
    vars: VARS,
    secrets: { ...SECRETS(), VEIL_BETA_KEY_PASSWORD: `${PASSWORD}\r\n` },
  });
  assert.equal(run.status, 0, run.log);
  assert.equal(run.outputs.signed, 'true');
  assert.equal(run.outputs.artifact, 'veil-play-bundle-veil.example.com');
  assert.equal(run.outputs.certificate, keystores.beta.certificate);
  assert.ok(!run.log.includes(PASSWORD), 'the log never shows the password');
});

test('the bundle build refuses to run without a pin or a key', () => {
  for (const env of [
    { MODE: 'release', SIGNED: 'true', TLS_PINS: '' },
    { MODE: 'release', SIGNED: 'false', TLS_PINS: SPKI },
    { MODE: 'profile', SIGNED: 'true', TLS_PINS: SPKI },
  ]) {
    const dir = scriptsWorkspace('build-');
    const result = spawnSync('bash', ['scripts/ci/android-build.sh', 'bundle'], {
      cwd: dir,
      encoding: 'utf8',
      env: { PATH: `${stubTools(dir)}:${process.env.PATH}`, GITHUB_RUN_NUMBER: '42', ...env },
    });
    assert.equal(result.status, 1, JSON.stringify(env));
    assert.match(result.stdout, /::error::A Play bundle needs the server and pin/);
    assert.equal(flutterArgs(dir), null, 'flutter never ran');
  }
});

// --- The release bundle ---------------------------------------------------

test(
  'the Play bundle is built for release with the server and pin, then checked',
  jarsignerOnly,
  () => {
    const run = playBundle(ALL, {
      vars: { ...VARS, VEIL_BETA_TLS_PINS: `${SPKI}, ${LEAF}\n` },
      secrets: SECRETS(),
      ...withStubs(),
    });
    assert.equal(run.status, 0, run.log);
    assert.deepEqual(flutterArgs(run.dir), [
      'build',
      'appbundle',
      '--release',
      '--build-number=42',
      `--dart-define=VEIL_API_BASE_URL=${API}`,
      `--dart-define=VEIL_REALTIME_URL=${REALTIME}`,
      `--dart-define=VEIL_TLS_PINS=${SPKI},${LEAF}`,
    ]);
    assert.match(run.log, new RegExp(`Signed by the beta key: ${keystores.beta.certificate}`));
    assert.match(run.log, /Package io\.veil\.mobile, version code 42, target API level 36\./);
    // arm64-v8a and x86_64; the armeabi-v7a library, aligned to 4 KB, is
    // 32-bit and not loaded on phones with 16 KB pages.
    assert.match(
      run.log,
      /16 KB pages: the bundle asks for 16 KB alignment, and its 2 64-bit native libraries are aligned to 16 KB or more\./,
    );
    assert.ok(existsSync(join(run.workspace, BUNDLE)));

    // The upload step takes that file under the name the signing step gave.
    const upload = workflowJob('.github/workflows/play-bundle.yml', 'bundle').steps.find(
      (step) => step.name === 'Upload bundle',
    );
    assert.equal(upload.uses, 'actions/upload-artifact@v4');
    assert.equal(upload.with.name, '${{ steps.signing.outputs.artifact }}');
    assert.equal(upload.with.path, BUNDLE);
    assert.equal(run.steps.signing.outputs.artifact, 'veil-play-bundle-veil.example.com');
  },
);

for (const [label, fake, message] of [
  ['an unsigned bundle', { FAKE_UNSIGNED: '1' }, /::error::The bundle is not signed/],
  [
    'a bundle signed with another key',
    { FAKE_SIGN_KEYSTORE: 'other' },
    /::error::The bundle is not signed with the beta key alone/,
  ],
  [
    'a bundle whose version code is not the run number',
    { FAKE_VERSION_CODE: '41' },
    /::error::The bundle's version code is 41, not this run's number 42\./,
  ],
  ['a debuggable bundle', { FAKE_DEBUGGABLE: '1' }, /::error::The bundle is debuggable\./],
  [
    'a bundle for an API level Google Play no longer takes',
    { FAKE_TARGET_SDK: '35' },
    /::error::The bundle targets API level 35; Google Play takes 36 or higher\./,
  ],
  [
    'a bundle with another package name',
    { FAKE_PACKAGE: 'io.veil.other' },
    /::error::The bundle's package is io\.veil\.other, not io\.veil\.mobile\./,
  ],
  [
    'a bundle that asks for 4 KB alignment of its native libraries',
    { FAKE_PAGE_ALIGNMENT: 'PAGE_ALIGNMENT_4K' },
    /::error::The bundle does not ask for 16 KB alignment of its native libraries/,
  ],
  [
    'a bundle that asks for no alignment of its native libraries',
    { FAKE_PAGE_ALIGNMENT: 'none' },
    /::error::The bundle does not ask for 16 KB alignment of its native libraries/,
  ],
  [
    'a bundle with an arm64-v8a library aligned to 4 KB',
    { FAKE_UNALIGNED_LIB: 'arm64-v8a' },
    /::error::Not aligned to 16 KB pages: arm64-v8a\/libsqlite3mc\.so\. /,
  ],
  [
    'a bundle with an x86_64 library aligned to 4 KB',
    { FAKE_UNALIGNED_LIB: 'x86_64' },
    /::error::Not aligned to 16 KB pages: x86_64\/libsqlite3mc\.so\. /,
  ],
]) {
  test(`the check stops ${label}`, jarsignerOnly, () => {
    const extra = { ...fake };
    if (extra.FAKE_SIGN_KEYSTORE) {
      extra.FAKE_SIGN_KEYSTORE = keystores.other.file;
      extra.FAKE_SIGN_PASSWORD = PASSWORD;
    }
    const run = playBundle(ALL, { vars: VARS, secrets: SECRETS(), ...withStubs(extra) });
    assert.equal(run.status, 1, run.log);
    assert.equal(run.failed, 'Check the bundle');
    assert.match(run.log, message);
  });
}

test('the check takes a bundle that asks for 64 KB alignment', jarsignerOnly, () => {
  const run = playBundle(ALL, {
    vars: VARS,
    secrets: SECRETS(),
    ...withStubs({ FAKE_PAGE_ALIGNMENT: 'PAGE_ALIGNMENT_64K' }),
  });
  assert.equal(run.status, 0, run.log);
});

test('a 32-bit library aligned to 4 KB does not stop the check', jarsignerOnly, () => {
  const run = playBundle(ALL, {
    vars: VARS,
    secrets: SECRETS(),
    ...withStubs({ FAKE_UNALIGNED_LIB: 'armeabi-v7a' }),
  });
  assert.equal(run.status, 0, run.log);
});

// Builds and signs a good bundle, lets `change` edit its files (unzipped in a
// directory) and zips back the paths it returns, then runs the check alone.
function checkChangedBundle(change) {
  const run = playBundle(ALL.slice(0, 3), { vars: VARS, secrets: SECRETS(), ...withStubs() });
  assert.equal(run.status, 0, run.log);
  const bundle = join(run.workspace, BUNDLE);
  const work = mkdtempSync(join(scratch, 'tamper-'));
  execFileSync('unzip', ['-q', bundle, '-d', work]);
  execFileSync('zip', ['-q', bundle, ...change(work)], { cwd: work });
  return spawnSync('bash', ['scripts/ci/android-check.sh', 'bundle'], {
    cwd: run.workspace,
    encoding: 'utf8',
    env: {
      PATH: `${join(run.dir, 'bin')}:${process.env.PATH}`,
      GITHUB_RUN_NUMBER: '42',
      CERTIFICATE: keystores.beta.certificate,
    },
  });
}

test('the check stops a bundle changed after it was signed', jarsignerOnly, () => {
  const check = checkChangedBundle((work) => {
    const manifest = join(work, 'base/manifest/AndroidManifest.xml');
    writeFileSync(manifest, readFileSync(manifest, 'utf8').replace('Veil', 'Veli'));
    return ['base/manifest/AndroidManifest.xml'];
  });
  assert.equal(check.status, 1, check.stdout);
  assert.match(check.stdout, /::error::The bundle is not signed, or its signature does not match/);
});

// jarsigner still prints "jar verified." for a signed bundle that has a file
// added after signing; only a warning below it says some entries are not
// signed.
test('the check stops a bundle with a file added after it was signed', jarsignerOnly, () => {
  const check = checkChangedBundle((work) => {
    mkdirSync(join(work, 'base/assets'), { recursive: true });
    writeFileSync(join(work, 'base/assets/added.txt'), 'added after signing\n');
    return ['base/assets/added.txt'];
  });
  assert.equal(check.status, 1, check.stdout);
  assert.match(
    check.stdout,
    /::error::The bundle has files that are not signed: it was changed after it was signed\./,
  );
});

// --- Pull requests ----------------------------------------------------------

test(
  "ci.yml's release check builds and checks a bundle with no secret and uploads nothing",
  jarsignerOnly,
  () => {
    const job = workflowJob('.github/workflows/ci.yml', 'android-release-check');
    const text = JSON.stringify(job);
    assert.ok(!/\b(vars|secrets)\./.test(text), 'no repository variable or secret reaches it');
    assert.ok(
      job.steps.every((step) => !step.uses?.startsWith('actions/upload-artifact')),
      'nothing is uploaded',
    );
    assert.match(job.if, /github\.event_name == 'pull_request'/);

    const run = runJob({
      scratch,
      file: '.github/workflows/ci.yml',
      job: 'android-release-check',
      steps: [
        'Placeholder server and pin',
        'Throwaway signing key',
        'Build the release bundle',
        'Check the release bundle',
      ],
      event: 'pull_request',
      ...withStubs(),
    });
    assert.equal(run.status, 0, run.log);
    const args = flutterArgs(run.dir);
    assert.deepEqual(args.slice(0, 4), ['build', 'appbundle', '--release', '--build-number=42']);
    assert.ok(args.includes(`--dart-define=VEIL_API_BASE_URL=${API}`));
    assert.ok(args.some((arg) => arg.startsWith('--dart-define=VEIL_TLS_PINS=spki:')));
    // The log names the key it signed with; this job never sees the beta key.
    assert.match(run.log, /Throwaway key certificate SHA-256: [0-9a-f]{64}/);
    assert.match(run.log, /Signed with the throwaway key; version code 42\./);
    assert.match(run.log, /Signed by the throwaway key: [0-9a-f]{64}/);
    assert.ok(!/beta key/i.test(run.log), run.log);
  },
);

// --- bundletool -------------------------------------------------------------

test('a bundletool download that does not match the pinned SHA-256 stops the build', () => {
  const dir = scriptsWorkspace('bundletool-');
  const fake = join(dir, 'fake.jar');
  writeFileSync(fake, 'not bundletool');
  const githubPath = join(dir, 'path');
  writeFileSync(githubPath, '');
  const result = spawnSync('bash', ['scripts/ci/bundletool.sh'], {
    cwd: dir,
    encoding: 'utf8',
    env: {
      PATH: process.env.PATH,
      RUNNER_TEMP: dir,
      GITHUB_PATH: githubPath,
      BUNDLETOOL_URL: `file://${fake}`,
    },
  });
  assert.equal(result.status, 1, `${result.stdout}${result.stderr}`);
  assert.match(result.stdout, /::error::The bundletool download does not match the SHA-256/);
  assert.equal(readFileSync(githubPath, 'utf8'), '', 'nothing is put on the PATH');
  assert.ok(!existsSync(join(dir, 'bundletool/bundletool')));
});
