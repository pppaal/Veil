import {
  existsSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  readdirSync,
  rmSync,
  statSync,
  writeFileSync,
} from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join, relative, sep } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const API_SRC = 'apps/api/src';
const PRISMA_SCHEMA = 'apps/api/prisma/schema.prisma';
const CONTRACTS_SRC = 'packages/contracts/src';
const MOBILE_BACKUP_DIR = 'apps/mobile/lib/src/core/backup';
const APP_MODULE = 'apps/api/src/app.module.ts';
const ENV_SCHEMA = 'apps/api/src/common/config/env.schema.ts';
const LOGGING_INTERCEPTOR = 'apps/api/src/common/interceptors/logging.interceptor.ts';
const EXCEPTION_FILTER = 'apps/api/src/common/filters/api-exception.filter.ts';
const APP_LOGGER = 'apps/api/src/common/logger/app-logger.service.ts';
const API_MAIN = 'apps/api/src/main.ts';
const CADDY_DIR = 'infra/caddy';
const CADDYFILE = 'infra/caddy/Caddyfile';
// The private beta on a rented server: docker-compose.demo.yml, profile caddy.
const BETA_CADDYFILE = 'infra/caddy/beta/Caddyfile';
const GITATTRIBUTES = '.gitattributes';
const API_DOCKERFILE = 'apps/api/Dockerfile';

// Rule ids prefix every failure so the self-test can tell that a seeded
// violation was caught by the rule it targets, not by accident.
const RULES = {
  noRecoveryRoutes: 'no-recovery-routes',
  noRecoveryModules: 'no-recovery-modules',
  noRecoveryModels: 'no-recovery-models',
  noRecoveryContracts: 'no-recovery-contracts',
  noMobileBackup: 'no-mobile-backup',
  noPasswordReset: 'no-password-reset',
  strictEnvBooleans: 'strict-env-booleans',
  noRawUrlLogging: 'no-raw-url-logging',
  loggingThroughAppLogger: 'logging-through-app-logger',
  authBeforeThrottle: 'auth-before-throttle',
  caddyStripsClientIp: 'caddy-strips-client-ip',
  caddyKeepsViewerHeaders: 'caddy-keeps-viewer-headers',
  corsThroughSharedOptions: 'cors-through-shared-options',
  noDatabaseDumps: 'no-database-dumps',
  caddyEnvForwarded: 'caddy-env-forwarded',
  caddyBetaFollowsProduction: 'caddy-beta-follows-production',
  caddyBetaReusesKey: 'caddy-beta-reuses-key',
  lfLineEndings: 'lf-line-endings',
  entrypointStripsCr: 'entrypoint-strips-cr',
};

// Files read inside Linux containers. Git for Windows checks text out with
// CRLF by default, and a CRLF shell script cannot even start there, so
// .gitattributes must pin each of these patterns to eol=lf.
const LF_PATTERNS = [
  '*.sh',
  'Dockerfile',
  'Caddyfile',
  '*.yml',
  '*.yaml',
  '.env*.example',
  '*.conf',
];

// Deployment files: every root docker-compose*.yml and everything under
// infra/.
const INFRA_DIR = 'infra';
const DATABASE_DUMP_TOOLS = /\b(pg_dump|pg_dumpall|pg_basebackup|pgbackrest|wal-g)\b/;

// Response headers the API sets on the one-time link viewer (/demo/s.html,
// apps/api/src/web-assets.ts) that a Caddy `header` line must not replace or
// duplicate. A `?Name value` default applies only where the API set none.
const VIEWER_HEADER_OVERRIDE =
  /^[ \t]*[>+]?(Referrer-Policy|Content-Security-Policy|Cache-Control)[ \t]/im;

// The body of every reverse_proxy directive (empty when it has no block).
// Brace-balanced, because placeholders such as {remote_host} nest inside it.
const reverseProxyBlocks = (caddyfile) =>
  [...caddyfile.matchAll(/^[ \t]*reverse_proxy\b[^\n{]*(\{)?/gm)].map((match) => {
    if (!match[1]) {
      return '';
    }
    const start = match.index + match[0].length;
    let depth = 1;
    let end = start;
    while (end < caddyfile.length && depth > 0) {
      if (caddyfile[end] === '{') depth += 1;
      if (caddyfile[end] === '}') depth -= 1;
      end += 1;
    }
    return caddyfile.slice(start, end - 1);
  });

// Every environment variable the Caddyfile reads: {$NAME} and {$NAME:default}
// when the file is loaded, {env.NAME} at runtime. Comments are skipped.
const caddyfileVariables = (caddyfile) => {
  const code = caddyfile
    .split('\n')
    .map((line) => line.replace(/(^|\s)#.*$/, '$1'))
    .join('\n');
  const names = [
    ...[...code.matchAll(/\{\$([A-Za-z_][A-Za-z0-9_]*)(?::[^}]*)?\}/g)].map((match) => match[1]),
    ...[...code.matchAll(/\{env\.([A-Za-z_][A-Za-z0-9_]*)\}/g)].map((match) => match[1]),
  ];
  return [...new Set(names)].sort();
};

// The services of a compose file, each with the lines of its block. Enough
// YAML for compose files: block mappings by indentation, comments skipped.
const composeServices = (source) => {
  const lines = source.split('\n');
  const indentOf = (line) => line.length - line.trimStart().length;
  const meaningful = (line) => line.trim() !== '' && !line.trim().startsWith('#');
  const start = lines.findIndex((line) => /^services:\s*(#.*)?$/.test(line));
  if (start === -1) {
    return [];
  }
  const services = [];
  let serviceIndent = null;
  for (let index = start + 1; index < lines.length; index += 1) {
    const line = lines[index];
    if (!meaningful(line)) {
      continue;
    }
    const indent = indentOf(line);
    if (indent === 0) {
      break;
    }
    serviceIndent ??= indent;
    if (indent === serviceIndent) {
      const name = /^\s*["']?([\w.-]+)["']?\s*:/.exec(line)?.[1] ?? '';
      services.push({ name, lines: [] });
    } else if (services.length > 0) {
      services.at(-1).lines.push(line);
    }
  }
  return services;
};

// The names a service's `environment` sets, in map or list form.
const serviceEnvironment = (service) => {
  const names = new Set();
  const indentOf = (line) => line.length - line.trimStart().length;
  const keyIndent = Math.min(...service.lines.map(indentOf));
  const at = service.lines.findIndex(
    (line) => indentOf(line) === keyIndent && /^\s*environment\s*:/.test(line),
  );
  if (at === -1) {
    return names;
  }
  const inline = service.lines[at].replace(/^\s*environment\s*:\s*/, '').replace(/\s#.*$/, '');
  if (inline.startsWith('{') || inline.startsWith('[')) {
    for (const match of inline.matchAll(/["']?([A-Za-z_][A-Za-z0-9_]*)["']?\s*[:=,\]}]/g)) {
      names.add(match[1]);
    }
    return names;
  }
  for (const line of service.lines.slice(at + 1)) {
    if (line.trim().startsWith('#')) {
      continue;
    }
    // A list may sit at the key's own indent (`environment:` then `- A=1`).
    if (
      indentOf(line) < keyIndent ||
      (indentOf(line) === keyIndent && !line.trimStart().startsWith('-'))
    ) {
      break;
    }
    const entry = /^\s*(?:-\s*)?["']?([A-Za-z_][A-Za-z0-9_]*)["']?\s*(?:[:=]|$)/.exec(line);
    if (entry) {
      names.add(entry[1]);
    }
  }
  return names;
};

// A Caddyfile's lines without comments, blank lines or indentation.
const caddyLines = (caddyfile) =>
  caddyfile
    .split('\n')
    .map((line) =>
      line
        .replace(/(^|\s)#.*$/, '$1')
        .trim()
        .replace(/\s+/g, ' '),
    )
    .filter(Boolean);

// The top-level blocks of a Caddyfile other than the global options, each
// with its address line and the lines inside it. caddy fmt layout: a block
// opens at the end of a line and closes on a line of its own.
const caddySiteBlocks = (caddyfile) => {
  const sites = [];
  let depth = 0;
  for (const line of caddyLines(caddyfile)) {
    if (depth === 0) {
      if (line.endsWith('{')) {
        sites.push({ address: line.slice(0, -1).trim(), body: [] });
        depth = 1;
      }
      continue;
    }
    if (line === '}') {
      depth -= 1;
      if (depth === 0) {
        continue;
      }
    } else if (line === '{' || line.endsWith(' {')) {
      depth += 1;
    }
    sites.at(-1).body.push(line);
  }
  return sites.filter((site) => site.address !== '');
};

const TLS_REUSES_KEY = /(^|\n)tls \{\nreuse_private_keys\n\}/;

// The lines directly inside a Caddyfile's global options block (the
// leading block with no address), nested blocks left out.
const caddyGlobalOptions = (caddyfile) => {
  const lines = caddyLines(caddyfile);
  if (lines[0] !== '{') {
    return [];
  }
  const options = [];
  let depth = 1;
  for (const line of lines.slice(1)) {
    if (line === '}') {
      depth -= 1;
      if (depth === 0) {
        break;
      }
    } else if (line === '{' || line.endsWith(' {')) {
      if (depth === 1) {
        options.push(line);
      }
      depth += 1;
    } else if (depth === 1) {
      options.push(line);
    }
  }
  return options;
};

// Each storage clean deletes every certificate that has been expired for 14
// days together with its private key, and the next certificate then gets a
// new key despite reuse_private_keys (Caddy cleans at every start and every
// 24 hours by default). certmagic skips a clean while the last one is less
// than storage_clean_interval old, so the beta cleans at most once a year.
const STORAGE_CLEAN = /^storage_clean_interval (\S+)$/;
const MIN_STORAGE_CLEAN_HOURS = 365 * 24;
// Hours in a Caddy duration written as whole days or hours (365d, 8760h);
// null for anything else, which this check does not try to read.
const caddyDurationHours = (value) => {
  const match = /^(\d+)(d|h)$/.exec(value);
  if (!match) {
    return null;
  }
  return Number(match[1]) * (match[2] === 'd' ? 24 : 1);
};

// How the private beta's Caddyfile may differ from production's: the API's
// own settings name the two sites, each site keeps its TLS key on renewal,
// there is no ACME email (Caddy then asks Let's Encrypt only), and the
// global options set storage_clean_interval.
const BETA_DIFFERENCES =
  'its sites named {$VEIL_ALLOWED_ORIGINS} and {$VEIL_S3_PUBLIC_ENDPOINT}, tls { reuse_private_keys } in each site, no email and storage_clean_interval in the global options';
const BETA_SITE_NAMES = new Map([
  ['{$VEIL_ALLOWED_ORIGINS} {', '{$CADDY_PUBLIC_HOSTNAME} {'],
  ['{$VEIL_S3_PUBLIC_ENDPOINT} {', '{$CADDY_S3_HOSTNAME} {'],
]);
const productionShape = (caddyfile) =>
  caddyLines(caddyfile).filter((line) => !/^email\s/.test(line));
const betaShape = (caddyfile) => {
  const lines = caddyLines(caddyfile);
  const shape = [];
  // Nesting depth, and whether the open top-level block is the global options.
  let depth = 0;
  let global = false;
  for (let index = 0; index < lines.length; index += 1) {
    const line = lines[index];
    if (line === 'tls {' && lines[index + 1] === 'reuse_private_keys' && lines[index + 2] === '}') {
      index += 2;
      continue;
    }
    if (global && depth === 1 && STORAGE_CLEAN.test(line)) {
      continue;
    }
    if (line === '}') {
      depth -= 1;
    } else if (line === '{' || line.endsWith(' {')) {
      if (depth === 0) {
        global = line === '{' && index === 0;
      }
      depth += 1;
    }
    shape.push(BETA_SITE_NAMES.get(line) ?? line);
  }
  return shape;
};

// The Caddyfiles under infra/caddy a compose service mounts, by repository
// path.
const mountedCaddyfiles = (service) => [
  ...new Set(
    service.lines.flatMap((line) =>
      [...line.matchAll(/(?:^|[\s"'/])(infra\/caddy\/(?:[\w.-]+\/)*Caddyfile)(?=[:\s"']|$)/g)].map(
        (match) => match[1],
      ),
    ),
  ),
];

// An `image:` line naming an exact Caddy release of at least major.minor.
const caddyReleaseAtLeast = (line, major, minor) => {
  const match =
    /^\s*image\s*:\s*["']?(?:[\w.-]+(?::\d+)?\/)*caddy:(\d+)\.(\d+)\.(\d+)(?:-alpine)?(?:@sha256:[0-9a-f]{64})?["']?\s*$/.exec(
      line,
    );
  if (!match) {
    return false;
  }
  const [releaseMajor, releaseMinor] = [Number(match[1]), Number(match[2])];
  return releaseMajor > major || (releaseMajor === major && releaseMinor >= minor);
};

// A service runs Caddy when its image is Caddy's or it mounts the Caddyfile.
const runsCaddy = (service) =>
  service.lines.some(
    (line) =>
      /^\s*image\s*:\s*["']?(?:[\w.-]+(?::\d+)?\/)*caddy(?:[:@][^\s"']*)?["']?\s*$/.test(line) ||
      /Caddyfile/.test(line),
  );

export function runPolicyChecks(rootDir) {
  const failures = [];
  const display = (file) => relative(rootDir, file).split(sep).join('/');

  // A missing target is a failure, never a silent pass: renaming a file must
  // not switch its rule off.
  const collectFiles = (target) => {
    const absolute = join(rootDir, target);
    if (!existsSync(absolute)) {
      failures.push(`Policy target is missing: ${target}`);
      return [];
    }
    const walk = (path) =>
      statSync(path).isFile()
        ? [path]
        : readdirSync(path, { withFileTypes: true }).flatMap((entry) =>
            walk(join(path, entry.name)),
          );
    return walk(absolute);
  };

  const readTarget = (target) => {
    const [file] = collectFiles(target);
    return file ? readFileSync(file, 'utf8') : null;
  };

  const assertNoMatch = (target, pattern, message) => {
    for (const file of collectFiles(target)) {
      const source = readFileSync(file, 'utf8');
      if (pattern.test(source)) {
        failures.push(`${message}: ${display(file)}`);
      }
    }
  };

  const assertMatch = (target, pattern, message) => {
    const matched = collectFiles(target).some((file) => pattern.test(readFileSync(file, 'utf8')));
    if (!matched) {
      failures.push(`${message}: ${target}`);
    }
  };

  const directoriesUnder = (target) => {
    const absolute = join(rootDir, target);
    if (!existsSync(absolute)) {
      return [];
    }
    return readdirSync(absolute, { withFileTypes: true })
      .filter((entry) => entry.isDirectory())
      .flatMap((entry) => {
        const child = join(target, entry.name);
        return [child, ...directoriesUnder(child)];
      });
  };

  assertNoMatch(
    'apps/api/src/modules/push',
    /\b(messageBody|plaintext|bodyText|body_text|message_text|ciphertext|nonce)\b/i,
    'Push payloads must not reference plaintext or envelope fields',
  );

  assertMatch(
    'apps/api/src/modules/push/push.service.ts',
    /PUSH_PROVIDER|PushProvider/,
    'Push service must remain behind a provider seam',
  );

  assertNoMatch(
    'apps/api/src/modules/realtime/realtime.gateway.ts',
    /origin:\s*['"`]\*['"`]/,
    'Realtime gateway must not allow wildcard CORS origins',
  );

  assertNoMatch(
    'apps/api/src/modules/auth/auth.controller.ts',
    /password\s*reset|recovery/i,
    'Auth module must not contain recovery or reset flows',
  );

  assertNoMatch(
    APP_MODULE,
    /admin.*message|message.*viewer/i,
    'Backend must not add admin message viewers',
  );

  assertMatch('apps/api/src/main.ts', /helmet\(/, 'API bootstrap must enable security headers');

  assertMatch(
    'apps/api/src/main.ts',
    /ApiExceptionFilter/,
    'API bootstrap must register the structured API exception filter',
  );

  assertMatch(APP_LOGGER, /redactSensitiveFields/, 'Logger must route metadata through redaction');

  assertMatch(
    'apps/api/src/modules/device-transfer/device-transfer.service.ts',
    /transfer-complete:/,
    'Device transfer completion must require a new-device possession proof',
  );

  assertMatch(
    'apps/api/src/modules/attachments/attachments.service.ts',
    /headObject\(/,
    'Attachment completion must verify object storage state',
  );

  assertNoMatch(
    'apps/mobile/lib',
    /\b(print|debugPrint)\s*\(/,
    'Mobile runtime must not emit ad-hoc console logging',
  );

  assertNoMatch(
    'apps/mobile/pubspec.yaml',
    /firebase_crashlytics|sentry_flutter/i,
    'Crash reporting SDKs must not be added without privacy review',
  );

  assertNoMatch(
    LOGGING_INTERCEPTOR,
    /\b(body|ciphertext|nonce|transferToken|signature)\b/,
    'API request logging must not reference sensitive payload fields',
  );

  // No backup, no recovery: neither a route nor a module may offer one,
  // anywhere in the API (not just the auth controller).
  assertNoMatch(
    API_SRC,
    /@(?:Controller|Get|Post|Put|Patch|Delete)\(\s*[^)]*(?:recovery|backup)/i,
    `[${RULES.noRecoveryRoutes}] API routes must not offer recovery or backup`,
  );

  for (const directory of directoriesUnder(API_SRC)) {
    if (/(^|\/)modules\/(recovery|backup)$/.test(directory)) {
      failures.push(
        `[${RULES.noRecoveryModules}] API must not contain a recovery or backup module: ${directory}`,
      );
    }
  }

  // Nor may the schema keep a place to store one, the contracts describe
  // one, or the mobile app grow the code that would seal one.
  assertNoMatch(
    PRISMA_SCHEMA,
    /^\s*model\s+\w*(?:Recovery|Backup)\w*\s*\{|@@map\(\s*"[^"]*(?:recovery|backup)[^"]*"\s*\)/im,
    `[${RULES.noRecoveryModels}] The schema must not hold recovery or backup models`,
  );

  // Any declared name counts, type or value and in any case, so a runtime
  // constant such as RECOVERY_FORMAT cannot stand in for a removed type.
  assertNoMatch(
    CONTRACTS_SRC,
    /\b(?:interface|type|class|enum|const|let|var|function)\s+\w*(?:recovery|backup)\w*/i,
    `[${RULES.noRecoveryContracts}] Contracts must not describe recovery or backup payloads`,
  );

  if (existsSync(join(rootDir, MOBILE_BACKUP_DIR))) {
    failures.push(
      `[${RULES.noMobileBackup}] Mobile must not contain a backup module: ${MOBILE_BACKUP_DIR}`,
    );
  }

  assertNoMatch(
    API_SRC,
    /password\s*reset/i,
    `[${RULES.noPasswordReset}] API must not contain a password reset flow`,
  );

  // Boolean coercion turns the string 'false' into true, which once opened
  // the production crypto-audit gate.
  assertNoMatch(
    ENV_SCHEMA,
    /z\.coerce\.boolean\(/,
    `[${RULES.strictEnvBooleans}] Environment booleans must use envBoolean, not boolean coercion`,
  );

  // AppLoggerService is the one place that writes logs: it takes an event name
  // and chosen fields and redacts them. A raw Nest Logger or console call
  // writes whatever string it is handed, which is how a deleted account's id
  // and raw Prisma error text once reached the logs.
  for (const file of collectFiles(API_SRC)) {
    const path = display(file);
    if (path === APP_LOGGER || path.endsWith('.spec.ts')) {
      continue;
    }
    if (
      /\bnew\s+Logger\s*\(|\bLogger\.(?:log|warn|error|debug|verbose|fatal)\s*\(|\bconsole\.\w+\s*\(/.test(
        readFileSync(file, 'utf8'),
      )
    ) {
      failures.push(
        `[${RULES.loggingThroughAppLogger}] API code must log through AppLoggerService: ${path}`,
      );
    }
  }

  // HTTP CORS is configured in one place, corsOptions(), which exposes the
  // Date header clients take the server clock from to stamp signed prekeys.
  // Its unit test covers only the helper, so an inline enableCors or a `cors`
  // option on NestFactory.create would pass every test and still hide Date
  // from a cross-origin web client. (`cors: false` turns CORS off, as the
  // realtime gateway does.)
  assertMatch(
    API_MAIN,
    /\.enableCors\(\s*corsOptions\(/,
    `[${RULES.corsThroughSharedOptions}] API bootstrap must configure CORS with enableCors(corsOptions(...))`,
  );
  for (const file of collectFiles(API_SRC)) {
    const path = display(file);
    if (path.endsWith('.spec.ts')) {
      continue;
    }
    const source = readFileSync(file, 'utf8');
    if (/\.enableCors\((?!\s*corsOptions\()|\bcors\s*:(?!\s*false\b)/.test(source)) {
      failures.push(
        `[${RULES.corsThroughSharedOptions}] CORS must be configured only through corsOptions(): ${path}`,
      );
    }
  }

  for (const target of [LOGGING_INTERCEPTOR, EXCEPTION_FILTER]) {
    assertNoMatch(
      target,
      /\b(?:request|req)\.url\b/,
      `[${RULES.noRawUrlLogging}] Request telemetry must log the route template, never the raw URL`,
    );
  }

  const appModule = readTarget(APP_MODULE);
  if (appModule !== null) {
    const appGuards = [...appModule.matchAll(/\{[^{}]*\bAPP_GUARD\b[^{}]*\}/g)].map(
      ([provider]) => /useClass:\s*(\w+)/.exec(provider)?.[1],
    );
    const auth = appGuards.indexOf('JwtAuthGuard');
    const throttle = appGuards.indexOf('CfThrottlerGuard');
    if (auth === -1 || throttle === -1 || auth > throttle) {
      failures.push(
        `[${RULES.authBeforeThrottle}] JwtAuthGuard's APP_GUARD must be registered before CfThrottlerGuard's: ${APP_MODULE}`,
      );
    }
  }

  // No database dumps or base backups in the deployment: a dump keeps deleted
  // accounts, burned one-time links and expired ciphertext past every window
  // docs/metadata-retention.md publishes (the same reason Redis keeps no AOF).
  const composeFiles = readdirSync(rootDir).filter((name) =>
    /^docker-compose.*\.ya?ml$/.test(name),
  );
  for (const file of [
    ...composeFiles.map((name) => join(rootDir, name)),
    ...collectFiles(INFRA_DIR),
  ]) {
    if (DATABASE_DUMP_TOOLS.test(readFileSync(file, 'utf8'))) {
      failures.push(
        `[${RULES.noDatabaseDumps}] Deployment files must not dump or back up the database: ${display(file)}`,
      );
    }
  }

  // Every Caddyfile under infra/caddy (production's and the private beta's)
  // must overwrite client-supplied forwarding headers on every proxied
  // request and keep client addresses out of its access log.
  const caddyfiles = new Map();
  for (const target of [CADDYFILE, BETA_CADDYFILE]) {
    const source = readTarget(target);
    if (source !== null) {
      caddyfiles.set(target, source);
    }
  }
  for (const file of collectFiles(CADDY_DIR)) {
    const path = display(file);
    if (/(^|\/)Caddyfile$/.test(path) && !caddyfiles.has(path)) {
      caddyfiles.set(path, readFileSync(file, 'utf8'));
    }
  }
  for (const [path, caddyfile] of caddyfiles) {
    const proxies = reverseProxyBlocks(caddyfile);
    const unstripped = proxies.filter((block) => !/header_up\s+-CF-Connecting-IP\b/.test(block));
    if (proxies.length === 0 || unstripped.length > 0) {
      failures.push(
        `[${RULES.caddyStripsClientIp}] Every reverse_proxy must strip CF-Connecting-IP (header_up -CF-Connecting-IP): ${path}`,
      );
    }
    if (!/request>remote_ip\s+delete/.test(caddyfile)) {
      failures.push(
        `[${RULES.caddyStripsClientIp}] Caddy access log must delete request>remote_ip: ${path}`,
      );
    }

    // The app shares one-time links as <relay>/demo/s.html#<id>.<key>. The
    // API serves the viewer under /demo with no-referrer, no-store and its own
    // CSP; Caddy must neither strip the prefix nor overwrite those headers.
    if (/^[ \t]*handle_path[ \t]+\/demo/m.test(caddyfile)) {
      failures.push(
        `[${RULES.caddyKeepsViewerHeaders}] /demo must be proxied with handle, not handle_path (the API serves it under /demo): ${path}`,
      );
    }
    const override = VIEWER_HEADER_OVERRIDE.exec(caddyfile);
    if (override) {
      failures.push(
        `[${RULES.caddyKeepsViewerHeaders}] Caddy must not replace the API's ${override[1]} (use ?${override[1]} for a default): ${path}`,
      );
    }
  }

  // The private beta's Caddyfile is production's with BETA_DIFFERENCES only,
  // so a change to production's headers, proxy rules or log filter cannot
  // leave the beta behind.
  const production = caddyfiles.get(CADDYFILE);
  const beta = caddyfiles.get(BETA_CADDYFILE);
  if (production !== undefined && beta !== undefined) {
    const expected = productionShape(production);
    const actual = betaShape(beta);
    const at = expected.findIndex((line, index) => actual[index] !== line);
    const index = at === -1 && actual.length !== expected.length ? expected.length : at;
    if (index !== -1) {
      failures.push(
        `[${RULES.caddyBetaFollowsProduction}] ${BETA_CADDYFILE} must be ${CADDYFILE} with only ${BETA_DIFFERENCES}; first difference: expected ${JSON.stringify(expected[index] ?? '(end of file)')}, found ${JSON.stringify(actual[index] ?? '(end of file)')}`,
      );
    }

    // A Google Play build pins the leaf key of the beta's API site. Caddy
    // makes a new key for every certificate unless the site says
    // reuse_private_keys, which only Caddy 2.8.0 and later understand.
    const sites = caddySiteBlocks(beta);
    const unpinnable = sites.filter((site) => !TLS_REUSES_KEY.test(site.body.join('\n')));
    if (sites.length === 0 || unpinnable.length > 0) {
      failures.push(
        `[${RULES.caddyBetaReusesKey}] Every site must keep its key on renewal (tls { reuse_private_keys }): ${BETA_CADDYFILE}${unpinnable.length > 0 ? ` (${unpinnable.map((site) => site.address).join(', ')})` : ''}`,
      );
    }
    // A key is only reused while it is stored: a storage clean deletes it
    // with any certificate expired for 14 days.
    const cleans = caddyGlobalOptions(beta)
      .map((line) => STORAGE_CLEAN.exec(line))
      .filter(Boolean);
    const hours = cleans.length === 1 ? caddyDurationHours(cleans[0][1]) : null;
    if (hours === null || hours < MIN_STORAGE_CLEAN_HOURS) {
      failures.push(
        `[${RULES.caddyBetaReusesKey}] The global options must set storage_clean_interval once, to 365d or longer: a storage clean deletes a certificate expired for 14 days together with its key, and the next certificate gets a new one: ${BETA_CADDYFILE}`,
      );
    }
  }

  // Caddy reads {$NAME} from its own container's environment, and an unset
  // one becomes empty: `email {$ACME_EMAIL}` with no ACME_EMAIL is a parse
  // error, so Caddy never starts. --env-file only feeds compose's ${...},
  // so every compose service that runs Caddy must list each name the
  // Caddyfile it mounts reads under environment (env_file is not read here).
  const composeTargets = [
    ...composeFiles.map((name) => join(rootDir, name)),
    ...collectFiles(INFRA_DIR).filter((file) => /\.ya?ml$/.test(file)),
  ];
  const mounted = new Set();
  for (const file of composeTargets) {
    for (const service of composeServices(readFileSync(file, 'utf8')).filter(runsCaddy)) {
      const sources = mountedCaddyfiles(service);
      if (sources.length === 0) {
        failures.push(
          `[${RULES.caddyEnvForwarded}] The ${service.name} service runs Caddy without a Caddyfile from ${CADDY_DIR}, so its variables cannot be checked: ${display(file)}`,
        );
      }
      for (const source of sources) {
        mounted.add(source);
        const caddyfile = caddyfiles.get(source);
        if (caddyfile === undefined) {
          failures.push(
            `[${RULES.caddyEnvForwarded}] The ${service.name} service mounts ${source}, which does not exist: ${display(file)}`,
          );
          continue;
        }
        const environment = serviceEnvironment(service);
        const missing = caddyfileVariables(caddyfile).filter((name) => !environment.has(name));
        if (missing.length > 0) {
          failures.push(
            `[${RULES.caddyEnvForwarded}] The ${service.name} service must pass ${missing.join(', ')} (read by ${source}) in its environment: ${display(file)}`,
          );
        }
        if (
          source === BETA_CADDYFILE &&
          !service.lines.some((line) => caddyReleaseAtLeast(line, 2, 8))
        ) {
          failures.push(
            `[${RULES.caddyBetaReusesKey}] The ${service.name} service runs ${BETA_CADDYFILE}, which needs reuse_private_keys: pin an exact Caddy release of 2.8.0 or later (image: caddy:X.Y.Z or caddy:X.Y.Z-alpine): ${display(file)}`,
          );
        }
      }
    }
  }
  for (const path of caddyfiles.keys()) {
    if (!mounted.has(path)) {
      failures.push(
        `[${RULES.caddyEnvForwarded}] No compose service runs ${path}, so its variables cannot be checked`,
      );
    }
  }

  // A Windows checkout writes CRLF unless .gitattributes pins LF, and a CRLF
  // docker-entrypoint.sh stops the API container from starting.
  if (!existsSync(join(rootDir, GITATTRIBUTES))) {
    failures.push(`[${RULES.lfLineEndings}] ${GITATTRIBUTES} is missing`);
  } else {
    const attributes = readFileSync(join(rootDir, GITATTRIBUTES), 'utf8');
    for (const pattern of LF_PATTERNS) {
      const escaped = pattern.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
      if (!new RegExp(`^${escaped}[ \\t].*\\beol=lf\\b`, 'm').test(attributes)) {
        failures.push(
          `[${RULES.lfLineEndings}] ${GITATTRIBUTES} must keep ${pattern} at LF (${pattern} text eol=lf)`,
        );
      }
    }
  }

  // Clones made before .gitattributes still have a CRLF entrypoint, so the
  // image strips the carriage returns before the script is ever run.
  const dockerfile = readTarget(API_DOCKERFILE);
  if (dockerfile !== null) {
    const strip = /^RUN\b.*\bsed\s+-i\s+(["'])s\/\\r\$\/\/\1\s+docker-entrypoint\.sh\b/m.exec(
      dockerfile,
    );
    const start = /^(?:CMD|ENTRYPOINT)\b.*docker-entrypoint\.sh/m.exec(dockerfile);
    if (!strip || (start && start.index < strip.index)) {
      failures.push(
        `[${RULES.entrypointStripsCr}] The image must strip CR from docker-entrypoint.sh before running it (RUN sed -i 's/\\r$//' docker-entrypoint.sh): ${API_DOCKERFILE}`,
      );
    }
  }

  return failures;
}

const FIXTURE_CADDYFILE = [
  '{',
  '\temail {$ACME_EMAIL}',
  '}',
  '',
  'site {',
  '\treverse_proxy api:3000 {',
  '\t\theader_up -CF-Connecting-IP',
  '\t\theader_up X-Forwarded-For {remote_host}',
  '\t}',
  '\tlog {',
  '\t\tformat filter {',
  '\t\t\tfields {',
  '\t\t\t\trequest>remote_ip delete',
  '\t\t\t}',
  '\t\t}',
  '\t}',
  '}',
  '',
].join('\n');

// A tree that satisfies every rule. Each seeded violation below changes one
// file of it.
export const CLEAN_FIXTURE = {
  'apps/api/src/modules/push/push.service.ts':
    'export const PUSH_PROVIDER = Symbol("PUSH_PROVIDER");\n',
  'apps/api/src/modules/realtime/realtime.gateway.ts':
    'export const cors = { origin: allowedOrigins };\n',
  'apps/api/src/modules/auth/auth.controller.ts':
    "@Controller('auth')\nexport class AuthController {}\n",
  [APP_MODULE]: [
    'providers: [',
    '  { provide: APP_GUARD, useClass: JwtAuthGuard },',
    '  { provide: APP_GUARD, useClass: CfThrottlerGuard },',
    ']',
    '',
  ].join('\n'),
  [API_MAIN]: [
    'const app = await NestFactory.create(AppModule, { bufferLogs: true });',
    'app.use(helmet());',
    'app.useGlobalFilters(new ApiExceptionFilter(logger));',
    'app.enableCors(corsOptions(config));',
    '',
  ].join('\n'),
  [APP_LOGGER]: "const logger = new Logger('VEIL');\nredactSensitiveFields(meta);\n",
  'apps/api/src/modules/device-transfer/device-transfer.service.ts':
    "const proof = 'transfer-complete:';\n",
  'apps/api/src/modules/attachments/attachments.service.ts': 'await storage.headObject(key);\n',
  'apps/mobile/lib/main.dart': 'void main() {}\n',
  [PRISMA_SCHEMA]: 'model User {\n  id String @id\n\n  @@map("users")\n}\n',
  [`${CONTRACTS_SRC}/index.ts`]: 'export interface RegisterRequest {\n  handle: string;\n}\n',
  'apps/mobile/pubspec.yaml': 'name: veil\n',
  [LOGGING_INTERCEPTOR]: "logger.info('request.completed', { route: routeTemplate(request) });\n",
  [EXCEPTION_FILTER]: "logger.warn('request.rejected', { route: routeTemplate(request) });\n",
  [ENV_SCHEMA]: 'VEIL_ENABLE_SWAGGER: envBoolean(false),\n',
  'docker-compose.prod.yml': [
    'services:',
    '  postgres:',
    '    image: postgres:16-alpine',
    '  caddy:',
    '    image: caddy:2-alpine',
    '    environment:',
    '      ACME_EMAIL: ${ACME_EMAIL:?ACME_EMAIL required}',
    '    volumes:',
    '      - ./infra/caddy/Caddyfile:/etc/caddy/Caddyfile:ro',
    '',
  ].join('\n'),
  [GITATTRIBUTES]: [
    '* text=auto eol=lf',
    ...LF_PATTERNS.map((pattern) => `${pattern} text eol=lf`),
    '',
  ].join('\n'),
  [API_DOCKERFILE]: [
    'WORKDIR /workspace/apps/api',
    "RUN sed -i 's/\\r$//' docker-entrypoint.sh && chmod +x docker-entrypoint.sh",
    'CMD ["./docker-entrypoint.sh"]',
    '',
  ].join('\n'),
  [CADDYFILE]: FIXTURE_CADDYFILE,
  // Production's with the beta's differences only.
  [BETA_CADDYFILE]: FIXTURE_CADDYFILE.replace(
    '\temail {$ACME_EMAIL}\n',
    '\tstorage_clean_interval 365d\n',
  ).replace('site {\n', 'site {\n\ttls {\n\t\treuse_private_keys\n\t}\n'),
  'docker-compose.demo.yml': [
    'services:',
    '  api:',
    '    image: veil-api',
    '  caddy:',
    '    image: caddy:2.11.9-alpine',
    '    profiles: [caddy]',
    '    volumes:',
    '      - ./infra/caddy/beta/Caddyfile:/etc/caddy/Caddyfile:ro',
    '',
  ].join('\n'),
};

const SEEDED_VIOLATIONS = [
  {
    rule: RULES.caddyBetaReusesKey,
    files: {
      [BETA_CADDYFILE]: CLEAN_FIXTURE[BETA_CADDYFILE].replace(
        '\tstorage_clean_interval 365d\n',
        '',
      ),
    },
  },
  {
    rule: RULES.caddyBetaReusesKey,
    files: {
      [BETA_CADDYFILE]: CLEAN_FIXTURE[BETA_CADDYFILE].replace(
        'storage_clean_interval 365d',
        'storage_clean_interval 24h',
      ),
    },
  },
  {
    rule: RULES.caddyBetaReusesKey,
    files: {
      [BETA_CADDYFILE]: CLEAN_FIXTURE[BETA_CADDYFILE].replace(
        '\ttls {\n\t\treuse_private_keys\n\t}\n',
        '',
      ),
    },
  },
  {
    rule: RULES.caddyBetaReusesKey,
    files: {
      'docker-compose.demo.yml': CLEAN_FIXTURE['docker-compose.demo.yml'].replace(
        'caddy:2.11.9-alpine',
        'caddy:2-alpine',
      ),
    },
  },
  {
    rule: RULES.caddyBetaReusesKey,
    files: {
      'docker-compose.demo.yml': CLEAN_FIXTURE['docker-compose.demo.yml'].replace(
        'caddy:2.11.9-alpine',
        'caddy:2.7.6-alpine',
      ),
    },
  },
  {
    rule: RULES.caddyBetaFollowsProduction,
    files: {
      [BETA_CADDYFILE]: CLEAN_FIXTURE[BETA_CADDYFILE].replace(
        '\t\theader_up X-Forwarded-For {remote_host}\n',
        '',
      ),
    },
  },
  {
    rule: RULES.caddyBetaFollowsProduction,
    files: {
      [BETA_CADDYFILE]: CLEAN_FIXTURE[BETA_CADDYFILE].replace(
        '\t\t\t\trequest>remote_ip delete\n',
        '\t\t\t\trequest>remote_ip delete\n\t\t\t\trequest>uri delete\n',
      ),
      [CADDYFILE]: CLEAN_FIXTURE[CADDYFILE].replace(
        '\t\t\t\trequest>remote_ip delete\n',
        '\t\t\t\trequest>remote_ip delete\n\t\t\t\trequest>headers delete\n',
      ),
    },
  },
  {
    rule: RULES.caddyStripsClientIp,
    files: {
      [BETA_CADDYFILE]: CLEAN_FIXTURE[BETA_CADDYFILE].replace(
        '\t\theader_up -CF-Connecting-IP\n',
        '',
      ),
    },
  },
  {
    rule: RULES.caddyEnvForwarded,
    files: {
      [BETA_CADDYFILE]: CLEAN_FIXTURE[BETA_CADDYFILE].replace(
        'site {',
        '{$VEIL_ALLOWED_ORIGINS} {',
      ),
    },
  },
  {
    rule: RULES.caddyEnvForwarded,
    files: {
      'docker-compose.demo.yml': CLEAN_FIXTURE['docker-compose.demo.yml'].replace(
        'infra/caddy/beta/Caddyfile',
        'infra/caddy/Caddyfile',
      ),
    },
  },
  {
    rule: RULES.caddyEnvForwarded,
    files: {
      'docker-compose.prod.yml': CLEAN_FIXTURE['docker-compose.prod.yml'].replace(
        '      ACME_EMAIL: ${ACME_EMAIL:?ACME_EMAIL required}\n',
        '      CADDY_PUBLIC_HOSTNAME: ${CADDY_PUBLIC_HOSTNAME}\n',
      ),
    },
  },
  {
    rule: RULES.caddyEnvForwarded,
    files: {
      [CADDYFILE]: `${CLEAN_FIXTURE[CADDYFILE]}{$CADDY_S3_HOSTNAME} {\n\treverse_proxy minio:9000 {\n\t\theader_up -CF-Connecting-IP\n\t}\n}\n`,
    },
  },
  {
    rule: RULES.caddyEnvForwarded,
    files: { 'docker-compose.prod.yml': 'services:\n  postgres:\n    image: postgres:16-alpine\n' },
  },
  {
    rule: RULES.lfLineEndings,
    files: { [GITATTRIBUTES]: CLEAN_FIXTURE[GITATTRIBUTES].replace('*.sh text eol=lf\n', '') },
  },
  {
    rule: RULES.lfLineEndings,
    files: {
      [GITATTRIBUTES]: CLEAN_FIXTURE[GITATTRIBUTES].replace('*.sh text eol=lf', '*.sh text'),
    },
  },
  {
    rule: RULES.entrypointStripsCr,
    files: {
      [API_DOCKERFILE]: CLEAN_FIXTURE[API_DOCKERFILE].replace(
        "sed -i 's/\\r$//' docker-entrypoint.sh && ",
        '',
      ),
    },
  },
  {
    rule: RULES.noDatabaseDumps,
    files: {
      'docker-compose.prod.yml': `${CLEAN_FIXTURE['docker-compose.prod.yml']}  backup:\n    command: ["sh", "-c", "pg_dump -F c -f /backups/db.dump"]\n`,
    },
  },
  {
    rule: RULES.noRecoveryRoutes,
    files: {
      'apps/api/src/modules/vault/vault.controller.ts':
        "@Controller('vault')\nclass V { @Put('backup') put() {} }\n",
    },
  },
  {
    rule: RULES.noRecoveryRoutes,
    files: {
      'apps/api/src/modules/keys/keys.controller.ts':
        "@Controller('recovery/keys')\nexport class K {}\n",
    },
  },
  {
    rule: RULES.noRecoveryModules,
    files: { 'apps/api/src/modules/recovery/recovery.module.ts': 'export class SealedModule {}\n' },
  },
  {
    rule: RULES.noRecoveryModules,
    files: { 'apps/api/src/modules/backup/index.ts': 'export {};\n' },
  },
  {
    rule: RULES.noRecoveryModels,
    files: {
      [PRISMA_SCHEMA]: `${CLEAN_FIXTURE[PRISMA_SCHEMA]}model RecoveryBlob {\n  userId String @id\n}\n`,
    },
  },
  {
    rule: RULES.noRecoveryModels,
    files: {
      [PRISMA_SCHEMA]: `${CLEAN_FIXTURE[PRISMA_SCHEMA]}model Vault {\n  id String @id\n\n  @@map("key_backups")\n}\n`,
    },
  },
  {
    rule: RULES.noRecoveryContracts,
    files: {
      [`${CONTRACTS_SRC}/index.ts`]:
        'export interface UpsertRecoveryBackupRequest {\n  ciphertext: string;\n}\n',
    },
  },
  {
    rule: RULES.noRecoveryContracts,
    files: {
      [`${CONTRACTS_SRC}/vault.ts`]: "export const RECOVERY_FORMAT = 'sealed-v1';\n",
    },
  },
  {
    rule: RULES.noMobileBackup,
    files: { [`${MOBILE_BACKUP_DIR}/backup_envelope.dart`]: 'class BackupEnvelope {}\n' },
  },
  {
    rule: RULES.noPasswordReset,
    files: { 'apps/api/src/modules/account/account.service.ts': 'async startPasswordReset() {}\n' },
  },
  {
    rule: RULES.strictEnvBooleans,
    files: { [ENV_SCHEMA]: 'VEIL_AUDITED_CRYPTO_ATTESTED: z.coerce.boolean().default(false),\n' },
  },
  {
    rule: RULES.noRawUrlLogging,
    files: { [LOGGING_INTERCEPTOR]: "logger.info('request.completed', { path: request.url });\n" },
  },
  {
    rule: RULES.noRawUrlLogging,
    files: { [EXCEPTION_FILTER]: "logger.warn('request.rejected', { path: req.url });\n" },
  },
  {
    rule: RULES.loggingThroughAppLogger,
    files: {
      'apps/api/src/modules/account/account.service.ts':
        'private readonly logger = new Logger(AccountService.name);\n',
    },
  },
  {
    rule: RULES.loggingThroughAppLogger,
    files: { 'apps/api/src/modules/push/push.provider.ts': 'console.error(error.message);\n' },
  },
  {
    rule: RULES.authBeforeThrottle,
    files: {
      [APP_MODULE]: [
        'providers: [',
        '  { provide: APP_GUARD, useClass: CfThrottlerGuard },',
        '  { provide: APP_GUARD, useClass: JwtAuthGuard },',
        ']',
        '',
      ].join('\n'),
    },
  },
  {
    rule: RULES.corsThroughSharedOptions,
    files: {
      [API_MAIN]: CLEAN_FIXTURE[API_MAIN].replace(
        'app.enableCors(corsOptions(config));',
        'app.enableCors({ origin: allowedOrigins, credentials: false });',
      ),
    },
  },
  {
    rule: RULES.corsThroughSharedOptions,
    files: {
      [API_MAIN]: CLEAN_FIXTURE[API_MAIN].replace('{ bufferLogs: true }', '{ cors: true }'),
    },
  },
  {
    rule: RULES.corsThroughSharedOptions,
    files: {
      'apps/api/src/bootstrap/http.ts': "app.enableCors({ origin: '*' });\n",
    },
  },
  {
    rule: RULES.caddyStripsClientIp,
    files: {
      [CADDYFILE]: CLEAN_FIXTURE[CADDYFILE].replace('\t\theader_up -CF-Connecting-IP\n', ''),
    },
  },
  {
    rule: RULES.caddyStripsClientIp,
    files: {
      [CADDYFILE]: `${CLEAN_FIXTURE[CADDYFILE]}s3 {\n\treverse_proxy minio:9000\n}\n`,
    },
  },
  {
    rule: RULES.caddyStripsClientIp,
    files: {
      [CADDYFILE]: CLEAN_FIXTURE[CADDYFILE].replace(
        'request>remote_ip delete',
        'request>headers delete',
      ),
    },
  },
  {
    rule: RULES.caddyKeepsViewerHeaders,
    files: {
      [CADDYFILE]: CLEAN_FIXTURE[CADDYFILE].replace(
        '\treverse_proxy api:3000 {',
        '\thandle_path /demo* {\n\t\treverse_proxy api:3000\n\t}\n\treverse_proxy api:3000 {',
      ),
    },
  },
  {
    rule: RULES.caddyKeepsViewerHeaders,
    files: {
      [CADDYFILE]: CLEAN_FIXTURE[CADDYFILE].replace(
        'site {\n',
        'site {\n\theader {\n\t\tReferrer-Policy "strict-origin-when-cross-origin"\n\t}\n',
      ),
    },
  },
];

export const writeTree = (rootDir, files) => {
  for (const [path, contents] of Object.entries(files)) {
    const absolute = join(rootDir, path);
    mkdirSync(dirname(absolute), { recursive: true });
    writeFileSync(absolute, contents);
  }
};

// Proves the gate can still fail: every seeded violation must be reported by
// the rule it targets, and the clean tree must pass.
export function runSelfTest() {
  const problems = [];
  const scratch = mkdtempSync(join(tmpdir(), 'veil-policy-self-test-'));
  try {
    const cleanRoot = join(scratch, 'clean');
    writeTree(cleanRoot, CLEAN_FIXTURE);
    const cleanFailures = runPolicyChecks(cleanRoot);
    if (cleanFailures.length > 0) {
      problems.push(`clean fixture failed: ${cleanFailures.join('; ')}`);
    }

    SEEDED_VIOLATIONS.forEach((violation, index) => {
      const root = join(scratch, `violation-${index}`);
      writeTree(root, { ...CLEAN_FIXTURE, ...violation.files });
      const failures = runPolicyChecks(root);
      if (!failures.some((failure) => failure.startsWith(`[${violation.rule}]`))) {
        problems.push(
          `seeded ${violation.rule} violation (${Object.keys(violation.files).join(', ')}) passed`,
        );
      }
    });
  } finally {
    rmSync(scratch, { recursive: true, force: true });
  }
  return problems;
}

const invokedDirectly = process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href;

if (invokedDirectly) {
  const selfTestProblems = runSelfTest();
  if (selfTestProblems.length > 0) {
    console.error('Policy check self-test failed:');
    for (const problem of selfTestProblems) {
      console.error(`  ${problem}`);
    }
    process.exit(1);
  }

  const repoRoot = fileURLToPath(new URL('..', import.meta.url));
  const failures = runPolicyChecks(repoRoot);
  if (failures.length > 0) {
    for (const failure of failures) {
      console.error(failure);
    }
    process.exit(1);
  }

  console.log(`Policy self-test passed (${SEEDED_VIOLATIONS.length} seeded violations caught).`);
  console.log('Policy checks passed.');
}
