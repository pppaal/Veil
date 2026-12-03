// Runs steps of a GitHub Actions job from .github/workflows the way a Linux
// runner does: each `run:` with `bash --noprofile --norc -eo pipefail`, in a
// checkout-like directory, with the step's `env:` and the job's `env:`
// evaluated from given vars, secrets and earlier steps' outputs. Shared by
// beta-signing.test.mjs and play-bundle.test.mjs. Not a test file itself
// (index.js loads only *.test.mjs).
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { chmodSync, cpSync, existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

export const repoRoot = fileURLToPath(new URL('../..', import.meta.url));

export const readRepoFile = (path) => readFileSync(join(repoRoot, path), 'utf8');

const indentOf = (line) => line.search(/\S/);
const isContent = (line) => line.trim() !== '' && !line.trim().startsWith('#');
const unquote = (value) => value.replace(/^(['"])(.*)\1$/, '$2');

// The `key: value` lines right under `header` (a line at `indent`), as a map.
function mapUnder(lines, header, indent) {
  const start = lines.findIndex((line) => line === `${' '.repeat(indent)}${header}`);
  if (start === -1) return {};
  const map = {};
  for (let i = start + 1; i < lines.length; i += 1) {
    const line = lines[i];
    if (!isContent(line)) continue;
    if (indentOf(line) <= indent) break;
    const match = /^\s*([A-Za-z0-9_-]+):\s*(.*)$/.exec(line);
    if (match) map[match[1]] = unquote(match[2].trim());
  }
  return map;
}

// The `key: value` lines at exactly `indent`, as a map.
function keysAt(lines, indent) {
  const map = {};
  for (const line of lines) {
    const match = /^(\s*)([A-Za-z0-9_-]+):\s*(.*)$/.exec(line);
    if (match && match[1].length === indent) map[match[2]] = unquote(match[3].trim());
  }
  return map;
}

// The `run:` of a step: one line, or a `|` block without its indentation.
function runOf(lines, indent) {
  const at = lines.findIndex((line) => line.startsWith(`${' '.repeat(indent)}run:`));
  if (at === -1) return undefined;
  const value = lines[at].slice(indent + 'run:'.length).trim();
  if (value !== '|') return value;
  const body = [];
  for (let i = at + 1; i < lines.length; i += 1) {
    if (lines[i].trim() !== '' && indentOf(lines[i]) <= indent) break;
    body.push(lines[i]);
  }
  const strip = Math.min(...body.filter((l) => l.trim()).map(indentOf));
  return `${body.map((l) => l.slice(strip)).join('\n')}\n`;
}

// A job of a workflow file: its env and its steps, in order.
export function workflowJob(file, job) {
  const lines = readRepoFile(file).split('\n');
  const start = lines.findIndex((line) => line === `  ${job}:`);
  assert.notEqual(start, -1, `${file} has a job ${job}`);
  let end = lines.findIndex((line, i) => i > start && /^ {0,2}\S/.test(line));
  if (end === -1) end = lines.length;
  const body = lines.slice(start + 1, end);
  const starts = body
    .map((line, i) => (/^ {6}- name: /.test(line) ? i : -1))
    .filter((i) => i !== -1);
  const steps = starts.map((from, n) => {
    const step = body.slice(from, starts[n + 1] ?? body.length);
    const keys = keysAt(step, 8);
    return {
      name: step[0].replace(/^ {6}- name: /, '').trim(),
      id: keys.id,
      uses: keys.uses,
      if: keys.if,
      env: mapUnder(step, 'env:', 8),
      with: mapUnder(step, 'with:', 8),
      run: runOf(step, 8),
    };
  });
  return { env: mapUnder(body, 'env:', 4), if: keysAt(body, 4).if, steps };
}

// Fills in `${{ ... }}` the way Actions does for the names these jobs use.
// An unset var or secret is the empty string; any other name fails the test.
function evaluate(value, context) {
  return value.replace(/\$\{\{\s*([^}]+?)\s*\}\}/g, (_, expression) => {
    const [root, ...path] = expression.split('.');
    if (root === 'vars' || root === 'secrets') return context[root][path[0]] ?? '';
    if (root === 'github' && path[0] === 'event_name') return context.event;
    if (root === 'steps' && path[1] === 'outputs') {
      return context.steps[path[0]]?.outputs?.[path[2]] ?? '';
    }
    assert.fail(`no value for \${{ ${expression} }} in this test`);
  });
}

let runs = 0;

// Runs the named steps of a job in order, as one job: the same workspace, the
// outputs of each step readable by the next, a directory a step appends to
// $GITHUB_PATH on the PATH of the steps after it. Stops at the first step that
// fails, as Actions does.
export function runJob({
  scratch,
  file,
  job,
  steps,
  vars = {},
  secrets = {},
  event = 'workflow_dispatch',
  outputs = {},
  env = {},
  prepare = () => ({}),
}) {
  runs += 1;
  const dir = join(scratch, `run-${runs}`);
  const workspace = join(dir, 'workspace');
  mkdirSync(join(workspace, 'apps/mobile/android'), { recursive: true });
  cpSync(join(repoRoot, 'scripts/ci'), join(workspace, 'scripts/ci'), { recursive: true });
  mkdirSync(join(dir, 'temp'));
  const extra = prepare(workspace, dir) ?? {};
  const definition = workflowJob(file, job);
  const context = { vars, secrets, event, steps: structuredClone(outputs) };
  const paths = [];
  let log = '';
  let status = 0;
  let failed = null;
  let last = {};
  for (const [n, name] of steps.entries()) {
    const step = definition.steps.find((s) => s.name === name);
    assert.ok(step, `${file} ${job} has a step named ${name}`);
    assert.ok(step.run, `${name} has a run`);
    const script = join(dir, `step-${n}.sh`);
    writeFileSync(script, step.run.endsWith('\n') ? step.run : `${step.run}\n`);
    const output = join(dir, `output-${n}`);
    const path = join(dir, `path-${n}`);
    writeFileSync(output, '');
    writeFileSync(path, '');
    const stepEnv = Object.fromEntries(
      Object.entries({ ...definition.env, ...step.env }).map(([k, v]) => [k, evaluate(v, context)]),
    );
    const result = spawnSync('bash', ['--noprofile', '--norc', '-eo', 'pipefail', script], {
      cwd: workspace,
      encoding: 'utf8',
      env: {
        HOME: process.env.HOME ?? dir,
        RUNNER_TEMP: join(dir, 'temp'),
        GITHUB_OUTPUT: output,
        GITHUB_PATH: path,
        GITHUB_RUN_NUMBER: '42',
        GITHUB_EVENT_NAME: event,
        ...env,
        ...extra,
        PATH: [...paths, extra.PATH ?? env.PATH ?? process.env.PATH].join(':'),
        ...stepEnv,
      },
    });
    log += `${result.stdout}${result.stderr}`;
    last = Object.fromEntries(
      readFileSync(output, 'utf8')
        .split('\n')
        .filter(Boolean)
        .map((line) => [line.slice(0, line.indexOf('=')), line.slice(line.indexOf('=') + 1)]),
    );
    if (step.id) context.steps[step.id] = { outputs: last };
    paths.unshift(...readFileSync(path, 'utf8').split('\n').filter(Boolean).reverse());
    status = result.status;
    if (status !== 0) {
      failed = name;
      break;
    }
  }
  return { status, failed, log, outputs: last, steps: context.steps, workspace, dir };
}

// Stand-ins for the Flutter tool and bundletool, written to <dir>/bin.
//
// `flutter build apk|appbundle` records its arguments, one per line, in
// <dir>/flutter-args. For an app bundle it then does what Gradle does with
// keystore.properties: zips a bundle whose base/manifest/AndroidManifest.xml
// carries the version code from --build-number, and signs it with jarsigner
// using the key keystore.properties names. FAKE_* variables make a bad
// bundle: FAKE_UNSIGNED, FAKE_SIGN_KEYSTORE (and FAKE_SIGN_PASSWORD,
// FAKE_SIGN_ALIAS) for another key, FAKE_VERSION_CODE, FAKE_DEBUGGABLE,
// FAKE_TARGET_SDK, FAKE_PACKAGE.
//
// `bundletool dump manifest --bundle <file>` prints that manifest; the real
// one prints the bundle's binary manifest as the same XML text.
export function stubTools(dir) {
  const bin = join(dir, 'bin');
  mkdirSync(bin, { recursive: true });
  const write = (name, text) => {
    writeFileSync(join(bin, name), text);
    chmodSync(join(bin, name), 0o755);
  };
  write(
    'flutter',
    `#!/usr/bin/env bash
set -eo pipefail
printf '%s\\n' "$@" > "${join(dir, 'flutter-args')}"
build=
for arg in "$@"; do
  case "$arg" in --build-number=*) build="\${arg#*=}" ;; esac
done
case "$1 $2" in
  "build apk")
    mode=debug
    for arg in "$@"; do
      case "$arg" in --profile) mode=profile ;; --release) mode=release ;; esac
    done
    mkdir -p build/app/outputs/flutter-apk
    : > "build/app/outputs/flutter-apk/app-\${mode}.apk"
    ;;
  "build appbundle")
    work=$(mktemp -d)
    mkdir -p "$work/base/manifest"
    debuggable=
    if [ -n "\${FAKE_DEBUGGABLE:-}" ]; then debuggable=' android:debuggable="true"'; fi
    cat > "$work/base/manifest/AndroidManifest.xml" <<EOF
<manifest xmlns:android="http://schemas.android.com/apk/res/android" android:versionCode="\${FAKE_VERSION_CODE:-\${build:-1}}" android:versionName="0.1.0" package="\${FAKE_PACKAGE:-io.veil.mobile}">
  <uses-sdk android:minSdkVersion="24" android:targetSdkVersion="\${FAKE_TARGET_SDK:-36}"/>
  <uses-permission android:name="android.permission.INTERNET"/>
  <application android:label="Veil"\${debuggable}/>
</manifest>
EOF
    out="$PWD/build/app/outputs/bundle/release"
    mkdir -p "$out"
    (cd "$work" && zip -qr "$out/app-release.aab" base)
    if [ -n "\${FAKE_UNSIGNED:-}" ]; then exit 0; fi
    props=android/keystore.properties
    get() { sed -n "s/^$1=//p" "$props"; }
    store=\${FAKE_SIGN_KEYSTORE:-$(get storeFile)}
    alias=\${FAKE_SIGN_ALIAS:-$(get keyAlias)}
    STORE_PASS=\${FAKE_SIGN_PASSWORD:-$(get storePassword)} \\
      KEY_PASS=\${FAKE_SIGN_PASSWORD:-$(get keyPassword)} \\
      jarsigner -keystore "$store" -storetype PKCS12 -storepass:env STORE_PASS \\
      -keypass:env KEY_PASS "$out/app-release.aab" "$alias" > /dev/null 2>&1
    ;;
  *)
    echo "stub flutter: unexpected $*" >&2
    exit 2
    ;;
esac
`,
  );
  write(
    'bundletool',
    `#!/bin/sh
[ "$1 $2 $3" = "dump manifest --bundle" ] || exit 2
exec unzip -p "$4" base/manifest/AndroidManifest.xml
`,
  );
  return bin;
}

// The arguments the stub flutter was last called with, or null.
export function flutterArgs(dir) {
  const file = join(dir, 'flutter-args');
  return existsSync(file) ? readFileSync(file, 'utf8').split('\n').slice(0, -1) : null;
}
