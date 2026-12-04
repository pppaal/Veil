import assert from 'node:assert/strict';
import { mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { after, test } from 'node:test';
import { fileURLToPath } from 'node:url';

import { CLEAN_FIXTURE, runPolicyChecks, runSelfTest, writeTree } from '../policy-check.mjs';

const scratch = mkdtempSync(join(tmpdir(), 'veil-policy-test-'));
after(() => rmSync(scratch, { recursive: true, force: true }));

const repoRoot = fileURLToPath(new URL('../..', import.meta.url));
const real = (path) => readFileSync(join(repoRoot, path), 'utf8');

let trees = 0;
const failuresFor = (files) => {
  trees += 1;
  const root = join(scratch, `tree-${trees}`);
  writeTree(root, { ...CLEAN_FIXTURE, ...files });
  return runPolicyChecks(root);
};

const SCHEMA = 'apps/api/prisma/schema.prisma';
const CADDYFILE = 'infra/caddy/Caddyfile';
const BETA_CADDYFILE = 'infra/caddy/beta/Caddyfile';
const DEMO_COMPOSE = 'docker-compose.demo.yml';

// The private beta's Caddyfile that policy-check accepts for a production
// one: no email, storage cleaned at most once a year, the API's settings as
// site names, and every site keeping its TLS key on renewal.
const BETA_SITE_NAMES = {
  '{$CADDY_PUBLIC_HOSTNAME}': '{$VEIL_ALLOWED_ORIGINS}',
  '{$CADDY_S3_HOSTNAME}': '{$VEIL_S3_PUBLIC_ENDPOINT}',
};
const STORAGE_CLEAN = '\tstorage_clean_interval 365d\n';
const betaOf = (production) =>
  production
    .replace(/^\temail .*\n/m, '')
    .replace(/^\{\n/m, `{\n${STORAGE_CLEAN}`)
    .replace(
      /^(\S[^\n]*) \{\n/gm,
      (_line, address) =>
        `${BETA_SITE_NAMES[address] ?? address} {\n\ttls {\n\t\treuse_private_keys\n\t}\n`,
    );

// docker-compose.demo.yml with only a caddy service running the beta.
const demoCompose = ({ image = 'caddy:2.11.9-alpine', environment = '' } = {}) =>
  [
    'services:',
    '  caddy:',
    `    image: ${image}`,
    ...(environment ? [environment] : []),
    '    volumes:',
    '      - ./infra/caddy/beta/Caddyfile:/etc/caddy/Caddyfile:ro',
    '',
  ].join('\n');

test('the clean fixture passes', () => {
  assert.deepEqual(failuresFor({}), []);
});

test('recovery model in schema fails', () => {
  const failures = failuresFor({
    [SCHEMA]: `${CLEAN_FIXTURE[SCHEMA]}model RecoveryBlob {\n  userId String @id\n}\n`,
  });
  assert.equal(failures.length, 1);
  assert.match(failures[0], /^\[no-recovery-models\]/);
});

test('a backup table behind an innocent model name fails', () => {
  const failures = failuresFor({
    [SCHEMA]: `${CLEAN_FIXTURE[SCHEMA]}model Vault {\n  id String @id\n\n  @@map("identity_backups")\n}\n`,
  });
  assert.match(failures.join('\n'), /\[no-recovery-models\]/);
});

test('recovery contract types fail', () => {
  const failures = failuresFor({
    'packages/contracts/src/index.ts': 'export interface RecoveryBackupResponse {}\n',
  });
  assert.match(failures.join('\n'), /\[no-recovery-contracts\]/);
});

test('recovery contract values and lowercase names fail too', () => {
  for (const source of [
    "export const RECOVERY_FORMAT = 'sealed-v1';\n",
    'export type keyBackupState = string;\n',
    'export function sealRecovery() {}\n',
  ]) {
    const failures = failuresFor({ 'packages/contracts/src/index.ts': source });
    assert.match(failures.join('\n'), /\[no-recovery-contracts\]/, source);
  }
});

test('a mobile backup module fails', () => {
  const failures = failuresFor({
    'apps/mobile/lib/src/core/backup/backup_envelope.dart': 'class BackupEnvelope {}\n',
  });
  assert.match(failures.join('\n'), /\[no-mobile-backup\]/);
});

test('a database dump anywhere in the deployment fails', () => {
  for (const files of [
    { 'docker-compose.backup.yml': 'services:\n  backup:\n    command: pg_dumpall -U veil\n' },
    { 'infra/cron/nightly.sh': 'pg_dump -h postgres veil > /backups/veil.sql\n' },
    { 'infra/docker/compose.yml': 'command: ["wal-g", "backup-push", "/data"]\n' },
  ]) {
    assert.match(failuresFor(files).join('\n'), /\[no-database-dumps\]/, Object.keys(files)[0]);
  }
});

test('CORS configured anywhere but corsOptions() fails', () => {
  const MAIN = 'apps/api/src/main.ts';
  for (const files of [
    { [MAIN]: CLEAN_FIXTURE[MAIN].replace('app.enableCors(corsOptions(config));\n', '') },
    {
      [MAIN]: CLEAN_FIXTURE[MAIN].replace(
        'corsOptions(config)',
        '{ origin: allowedOrigins, credentials: false }',
      ),
    },
    { [MAIN]: CLEAN_FIXTURE[MAIN].replace('{ bufferLogs: true }', '{ cors: { origin: true } }') },
    { 'apps/api/src/modules/realtime/realtime.gateway.ts': '@WebSocketGateway({ cors: true })\n' },
  ]) {
    const failures = failuresFor(files);
    assert.match(failures.join('\n'), /\[cors-through-shared-options\]/, JSON.stringify(files));
  }
  // Turning CORS off is not configuring it.
  assert.deepEqual(
    failuresFor({
      'apps/api/src/modules/realtime/realtime.gateway.ts': '@WebSocketGateway({ cors: false })\n',
    }),
    [],
  );
});

test('every seeded violation is caught by its own rule', () => {
  assert.deepEqual(runSelfTest(), []);
});

test('Caddy stripping /demo or replacing the viewer headers fails', () => {
  const withHeader = (line) =>
    CLEAN_FIXTURE[CADDYFILE].replace('site {\n', `site {\n\theader {\n\t\t${line}\n\t}\n`);
  for (const caddyfile of [
    CLEAN_FIXTURE[CADDYFILE].replace('\treverse_proxy api:3000 {', '\thandle_path /demo* {'),
    withHeader('Referrer-Policy "strict-origin-when-cross-origin"'),
    withHeader('>Referrer-Policy "origin"'),
    withHeader('+Cache-Control "public, max-age=60"'),
    withHeader('Content-Security-Policy "default-src \'self\'"'),
  ]) {
    assert.match(
      failuresFor({ [CADDYFILE]: caddyfile }).join('\n'),
      /\[caddy-keeps-viewer-headers\]/,
      caddyfile,
    );
  }
  // A default that applies only where the API set none, and the prefix kept.
  const kept = withHeader('?Referrer-Policy "strict-origin-when-cross-origin"').replace(
    '\treverse_proxy api:3000 {',
    '\thandle /demo* {\n\t}\n\treverse_proxy api:3000 {',
  );
  assert.deepEqual(failuresFor({ [CADDYFILE]: kept, [BETA_CADDYFILE]: betaOf(kept) }), []);

  // The private beta's Caddyfile is held to the same rules on its own.
  for (const beta of [
    betaOf(
      CLEAN_FIXTURE[CADDYFILE].replace('\treverse_proxy api:3000 {', '\thandle_path /demo* {'),
    ),
    betaOf(withHeader('Referrer-Policy "strict-origin-when-cross-origin"')),
  ]) {
    assert.match(
      failuresFor({ [BETA_CADDYFILE]: beta }).join('\n'),
      /\[caddy-keeps-viewer-headers\] .*: infra\/caddy\/beta\/Caddyfile$/m,
      beta,
    );
  }
});

test('a Caddyfile variable the caddy service is not given fails', () => {
  const COMPOSE = 'docker-compose.prod.yml';
  // The production shape before the fix: two hostnames forwarded, the ACME
  // address only in the env file, so Caddy read `email` with no address.
  const caddyfile = `{\n\temail {$ACME_EMAIL}\n}\n\n{$CADDY_PUBLIC_HOSTNAME} {\n${CLEAN_FIXTURE[
    CADDYFILE
  ].split('site {\n')[1].trimEnd()}\n`;
  const compose = (environment) =>
    [
      'services:',
      '  caddy:',
      '    image: caddy:2-alpine',
      environment,
      '    volumes:',
      '      - ./infra/caddy/Caddyfile:/etc/caddy/Caddyfile:ro',
      '',
    ].join('\n');
  // The beta follows production, so it reads VEIL_ALLOWED_ORIGINS here.
  const beta = {
    [BETA_CADDYFILE]: betaOf(caddyfile),
    [DEMO_COMPOSE]: demoCompose({
      environment: '    environment:\n      VEIL_ALLOWED_ORIGINS: ${VEIL_ALLOWED_ORIGINS:-}',
    }),
  };
  const failures = failuresFor({
    ...beta,
    [CADDYFILE]: caddyfile,
    [COMPOSE]: compose(
      '    environment:\n      CADDY_PUBLIC_HOSTNAME: ${CADDY_PUBLIC_HOSTNAME:?required}\n      CADDY_S3_HOSTNAME: ${CADDY_S3_HOSTNAME:?required}',
    ),
  });
  assert.equal(failures.length, 1, failures.join('\n'));
  assert.match(failures[0], /^\[caddy-env-forwarded\] The caddy service must pass ACME_EMAIL /);

  // Map form, list form (also at the key's own indent) and flow form all
  // forward the names; a name only in a comment is not read by Caddy.
  for (const environment of [
    '    environment:\n      CADDY_PUBLIC_HOSTNAME: ${CADDY_PUBLIC_HOSTNAME}\n      ACME_EMAIL: ${ACME_EMAIL:?required}',
    '    environment:\n      - CADDY_PUBLIC_HOSTNAME=${CADDY_PUBLIC_HOSTNAME}\n      - ACME_EMAIL',
    '    environment:\n    - "CADDY_PUBLIC_HOSTNAME=x"\n    - ACME_EMAIL=ops@example.com',
    '    environment: { CADDY_PUBLIC_HOSTNAME: x, ACME_EMAIL: y }',
  ]) {
    assert.deepEqual(
      failuresFor({
        ...beta,
        [CADDYFILE]: `# {$NOT_READ} is only mentioned here\n${caddyfile}`,
        [COMPOSE]: compose(environment),
      }),
      [],
      environment,
    );
  }

  // Defaults and runtime {env.NAME} placeholders are read from the same
  // environment, and a Caddy service under infra/ is checked too.
  const extra = failuresFor({
    [CADDYFILE]: `${caddyfile}:8080 {\n\trespond {$GREETING:hello} {env.STATUS_TEXT}\n}\n`,
    [COMPOSE]: compose(
      '    environment:\n      CADDY_PUBLIC_HOSTNAME: x\n      ACME_EMAIL: y\n      GREETING: z',
    ),
    'infra/docker/edge.yml': `${compose('    environment:\n      ACME_EMAIL: y')}`,
  }).join('\n');
  assert.match(
    extra,
    /must pass STATUS_TEXT \(read by infra\/caddy\/Caddyfile\) in its environment: docker-compose\.prod\.yml/,
  );
  assert.match(
    extra,
    /must pass CADDY_PUBLIC_HOSTNAME, GREETING, STATUS_TEXT .*: infra\/docker\/edge\.yml/,
  );
});

test('the production compose forwards every variable the real Caddyfile reads', () => {
  const failures = failuresFor({
    [CADDYFILE]: real(CADDYFILE),
    [BETA_CADDYFILE]: betaOf(real(CADDYFILE)),
    'docker-compose.prod.yml': real('docker-compose.prod.yml'),
  }).filter(
    (failure) => failure.startsWith('[caddy-env-forwarded]') && failure.endsWith('.prod.yml'),
  );
  assert.deepEqual(failures, []);
});

test('the real beta Caddyfile and demo compose pass every Caddy rule', () => {
  const failures = failuresFor({
    [CADDYFILE]: real(CADDYFILE),
    [BETA_CADDYFILE]: real(BETA_CADDYFILE),
    'docker-compose.prod.yml': real('docker-compose.prod.yml'),
    [DEMO_COMPOSE]: real(DEMO_COMPOSE),
  }).filter((failure) => failure.startsWith('[caddy-'));
  assert.deepEqual(failures, []);
  // And it is what betaOf makes of production's, comments aside.
  assert.deepEqual(
    failuresFor({ [CADDYFILE]: real(CADDYFILE), [BETA_CADDYFILE]: betaOf(real(CADDYFILE)) }).filter(
      (failure) => failure.startsWith('[caddy-beta-'),
    ),
    [],
  );
});

test('the beta Caddyfile may differ from production only in the beta differences', () => {
  const production = CLEAN_FIXTURE[CADDYFILE];
  const beta = betaOf(production);
  const follows = /^\[caddy-beta-follows-production\]/m;
  // Comments, blank lines and indentation are not directives.
  assert.deepEqual(
    failuresFor({
      [BETA_CADDYFILE]: `# Private beta.\n\n${beta.replace(/\t/g, '    ')}\n# end\n`,
    }),
    [],
  );
  for (const changed of [
    // A header production does not send, or one it sends dropped.
    beta.replace('site {\n', 'site {\n\theader {\n\t\tX-Debug "1"\n\t}\n'),
    beta.replace('\t\theader_up X-Forwarded-For {remote_host}\n', ''),
    // An access-log field kept that production deletes.
    beta.replace('\t\t\t\trequest>remote_ip delete\n', '\t\t\t\trequest>remote_ip keep\n'),
    // An ACME email, which production has and the beta leaves out.
    beta.replace(STORAGE_CLEAN, `\temail ops@example.com\n${STORAGE_CLEAN}`),
    // Directives appended after production's last one.
    `${beta}:8080 {\n\ttls {\n\t\treuse_private_keys\n\t}\n\trespond ok\n}\n`,
  ]) {
    assert.match(failuresFor({ [BETA_CADDYFILE]: changed }).join('\n'), follows, changed);
  }
  // A production change the beta does not follow fails too.
  assert.match(
    failuresFor({
      [CADDYFILE]: production.replace('site {\n', 'site {\n\tencode zstd gzip\n'),
    }).join('\n'),
    follows,
  );
});

test('the beta must clean expired certificates, and their keys, at most once a year', () => {
  const production = CLEAN_FIXTURE[CADDYFILE];
  const beta = betaOf(production);
  assert.match(beta, /^\{\n\tstorage_clean_interval 365d\n\}\n/);
  assert.deepEqual(failuresFor({ [BETA_CADDYFILE]: beta }), []);
  for (const interval of ['8760h', '400d', '1000000h']) {
    assert.deepEqual(
      failuresFor({
        [BETA_CADDYFILE]: beta.replace(
          'storage_clean_interval 365d',
          `storage_clean_interval ${interval}`,
        ),
      }),
      [],
      interval,
    );
  }
  const reuses =
    /^\[caddy-beta-reuses-key\] The global options must set storage_clean_interval once, to 365d or longer: /m;
  for (const [changed, why] of [
    // Caddy's default: a clean at every start and every 24 hours, so a
    // certificate expired for 14 days takes its key with it.
    [beta.replace(STORAGE_CLEAN, ''), 'left out'],
    [beta.replace('storage_clean_interval 365d', 'storage_clean_interval 24h'), '24h'],
    [beta.replace('storage_clean_interval 365d', 'storage_clean_interval 364d'), '364d'],
    // Not read: Caddy's docs do not list `off`, and compound durations are
    // not worth parsing here.
    [beta.replace('storage_clean_interval 365d', 'storage_clean_interval off'), 'off'],
    [beta.replace('storage_clean_interval 365d', 'storage_clean_interval 364d24h'), 'compound'],
    // Twice: Caddy would take one of them.
    [beta.replace(STORAGE_CLEAN, `${STORAGE_CLEAN}\tstorage_clean_interval 24h\n`), 'twice'],
  ]) {
    assert.match(failuresFor({ [BETA_CADDYFILE]: changed }).join('\n'), reuses, why);
  }
  // Only the global options can set it: inside a site block it is neither the
  // setting nor a difference production allows.
  const inSite = beta.replace(STORAGE_CLEAN, '').replace('site {\n', `site {\n${STORAGE_CLEAN}`);
  const failures = failuresFor({ [BETA_CADDYFILE]: inSite }).join('\n');
  assert.match(failures, reuses);
  assert.match(
    failures,
    /^\[caddy-beta-follows-production\] .*found "storage_clean_interval 365d"$/m,
  );
  // Nor inside a nested global block.
  const nested = `{\n\tservers {\n${STORAGE_CLEAN.replace('\t', '\t\t')}\t}\n}\n`;
  assert.match(
    failuresFor({
      [CADDYFILE]: production.replace(
        '{\n\temail {$ACME_EMAIL}\n}\n',
        '{\n\temail {$ACME_EMAIL}\n\tservers {\n\t}\n}\n',
      ),
      [BETA_CADDYFILE]: beta.replace(`{\n${STORAGE_CLEAN}}\n`, nested),
    }).join('\n'),
    reuses,
  );
});

test('every beta site must keep its TLS key, on a Caddy release that can', () => {
  const production = `${CLEAN_FIXTURE[CADDYFILE]}files {\n\treverse_proxy minio:9000 {\n\t\theader_up -CF-Connecting-IP\n\t}\n}\n`;
  const beta = betaOf(production);
  assert.deepEqual(failuresFor({ [CADDYFILE]: production, [BETA_CADDYFILE]: beta }), []);
  const reuses = /^\[caddy-beta-reuses-key\]/m;
  // The files site renews with a fresh key: the pin a build carries for it
  // would break at the next renewal.
  const filesWithoutReuse = beta.replace(
    'files {\n\ttls {\n\t\treuse_private_keys\n\t}\n',
    'files {\n',
  );
  assert.match(
    failuresFor({ [CADDYFILE]: production, [BETA_CADDYFILE]: filesWithoutReuse }).join('\n'),
    /^\[caddy-beta-reuses-key\] .* \(files\)$/m,
  );
  // reuse_private_keys outside a tls block is no setting at all.
  assert.match(
    failuresFor({
      [CADDYFILE]: production,
      [BETA_CADDYFILE]: beta.replace(
        'site {\n\ttls {\n\t\treuse_private_keys\n\t}\n',
        'site {\n\treuse_private_keys\n',
      ),
    }).join('\n'),
    reuses,
  );

  // Caddy added reuse_private_keys in 2.8.0; a floating tag can move to a
  // release that drops it.
  for (const image of [
    'caddy:2-alpine',
    'caddy:latest',
    'caddy',
    'caddy:2.7.6-alpine',
    'caddy:2.8',
    'caddy:2.11.9-builder',
  ]) {
    assert.match(failuresFor({ [DEMO_COMPOSE]: demoCompose({ image }) }).join('\n'), reuses, image);
  }
  for (const image of [
    'caddy:2.8.0',
    'caddy:2.11.9-alpine',
    'docker.io/library/caddy:2.11.9-alpine',
    '"caddy:3.0.0"',
    `caddy:2.11.9-alpine@sha256:${'a'.repeat(64)}`,
  ]) {
    assert.deepEqual(failuresFor({ [DEMO_COMPOSE]: demoCompose({ image }) }), [], image);
  }
});

test('a Caddy service must mount a Caddyfile that exists under infra/caddy', () => {
  for (const [compose, message] of [
    [
      demoCompose().replace('infra/caddy/beta/Caddyfile', 'infra/caddy/edge/Caddyfile'),
      /mounts infra\/caddy\/edge\/Caddyfile, which does not exist/,
    ],
    [
      demoCompose().replace('      - ./infra/caddy/beta/Caddyfile:/etc/caddy/Caddyfile:ro\n', ''),
      /runs Caddy without a Caddyfile from infra\/caddy/,
    ],
  ]) {
    const failures = failuresFor({ [DEMO_COMPOSE]: compose }).join('\n');
    assert.match(failures, message);
    // Nothing runs the beta Caddyfile any more either.
    assert.match(failures, /No compose service runs infra\/caddy\/beta\/Caddyfile/);
  }
});

test('container files without pinned LF line endings fail', () => {
  const ATTRIBUTES = '.gitattributes';
  const DOCKERFILE = 'apps/api/Dockerfile';
  for (const attributes of [
    CLEAN_FIXTURE[ATTRIBUTES].replace('Caddyfile text eol=lf\n', ''),
    CLEAN_FIXTURE[ATTRIBUTES].replace('*.conf text eol=lf\n', ''),
    CLEAN_FIXTURE[ATTRIBUTES].replace('.env*.example text eol=lf', '.env*.example text eol=crlf'),
    '* text=auto\n',
  ]) {
    assert.match(
      failuresFor({ [ATTRIBUTES]: attributes }).join('\n'),
      /\[lf-line-endings\]/,
      attributes,
    );
  }

  // The real image's step, before and after the change: chmod alone leaves a
  // CRLF clone's entrypoint unrunnable, and a strip after CMD is too late.
  for (const dockerfile of [
    'WORKDIR /workspace/apps/api\nRUN chmod +x docker-entrypoint.sh\nCMD ["./docker-entrypoint.sh"]\n',
    'CMD ["./docker-entrypoint.sh"]\nRUN sed -i \'s/\\r$//\' docker-entrypoint.sh\n',
  ]) {
    assert.match(
      failuresFor({ [DOCKERFILE]: dockerfile }).join('\n'),
      /\[entrypoint-strips-cr\]/,
      dockerfile,
    );
  }
});
