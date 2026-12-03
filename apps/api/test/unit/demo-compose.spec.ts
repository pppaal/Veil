import { createHash, createPrivateKey, randomBytes, X509Certificate } from 'node:crypto';
import { spawnSync } from 'node:child_process';
import { chmodSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

import { envSchema } from '../../src/common/config/env.schema';

// The private beta runs docker-compose.demo.yml with .env.beta in one of two
// ways: a Cloudflare Tunnel from the owner's PC (profile tunnel,
// docs/android-beta-today.md) or Caddy on a rented server (profile caddy,
// docs/vps-beta.md). These tests follow the VPS guide's own commands end to
// end: the settings it writes, what compose hands the api and caddy
// containers, the check Caddy's start script makes, and the TLS key and pin
// commands an owner runs to keep the pin a Google Play build carries.

const ROOT = join(__dirname, '../../../..');
const read = (path: string): string => readFileSync(join(ROOT, path), 'utf8');
const COMPOSE = 'docker-compose.demo.yml';
const GUIDE = 'docs/vps-beta.md';
const START = 'infra/caddy/beta/start.sh';

const scratch = mkdtempSync(join(tmpdir(), 'veil-demo-compose-'));
afterAll(() => rmSync(scratch, { recursive: true, force: true }));

const parseDotenv = (source: string): Map<string, string> => {
  const values = new Map<string, string>();
  for (const line of source.split('\n')) {
    const match = /^([A-Z0-9_]+)=(.*)$/.exec(line.trim());
    if (match) values.set(match[1], match[2]);
  }
  return values;
};

// The lines of one service, from `  name:` to the next service or top-level key.
const serviceLines = (compose: string, service: string): string[] => {
  const lines = compose.split('\n');
  const start = lines.indexOf(`  ${service}:`);
  if (start === -1) throw new Error(`${COMPOSE} has no ${service} service`);
  const end = lines.findIndex((line, index) => index > start && /^ {0,2}\S/.test(line));
  return lines.slice(start, end === -1 ? undefined : end);
};

// A service's `environment:` block. Plain block YAML only: any shape this
// reader does not understand fails instead of being skipped.
const serviceEnvironment = (compose: string, service: string): Map<string, string> => {
  const lines = serviceLines(compose, service);
  let index = lines.indexOf('    environment:');
  if (index === -1) throw new Error(`${service} has no environment block`);
  const environment = new Map<string, string>();
  for (index += 1; index < lines.length; index += 1) {
    const line = lines[index];
    if (line.trim() === '' || line.trim().startsWith('#')) continue;
    if (!line.startsWith('      ')) break;
    const entry = /^ {6}([A-Z0-9_]+): (.*)$/.exec(line);
    if (!entry) throw new Error(`unexpected line in ${service} environment: ${line}`);
    const value = entry[2];
    const quoted = /^"(.*)"$/.exec(value) ?? /^'(.*)'$/.exec(value);
    if (!quoted && /^[[{|>&*!"']/.test(value)) {
      throw new Error(`unsupported YAML value in ${service} environment: ${line}`);
    }
    environment.set(entry[1], quoted ? quoted[1] : value);
  }
  return environment;
};

// docker compose interpolation of ${VAR}, ${VAR:-default} and ${VAR:?error}.
const interpolate = (value: string, dotenv: ReadonlyMap<string, string>): string =>
  value.replace(
    /\$\{([A-Z0-9_]+)(?::([-?])([^}]*))?\}/g,
    (_match, name: string, operator?: string, argument?: string) => {
      const set = dotenv.get(name);
      if (set !== undefined && set !== '') return set;
      if (operator === '-') return argument ?? '';
      if (operator === '?') throw new Error(`compose refuses to start: ${name} ${argument}`);
      return '';
    },
  );

const containerEnv = (
  service: string,
  dotenv: ReadonlyMap<string, string>,
): Record<string, string> => {
  const env: Record<string, string> = {};
  for (const [key, raw] of serviceEnvironment(read(COMPOSE), service)) {
    env[key] = interpolate(raw, dotenv);
  }
  return env;
};

// The guide's bash blocks, also those indented under a list item, without
// that indentation.
const guideBlocks = (): string[] =>
  [...read(GUIDE).matchAll(/^( *)```bash\n([\s\S]*?)^\1```$/gm)].map(([, indent, body]) =>
    body
      .split('\n')
      .map((line) => (line.startsWith(indent) ? line.slice(indent.length) : line))
      .join('\n'),
  );

// A command as the container runs it, with the container's mount points
// replaced by the folders that stand in for them here.
const inFolders = (command: string, folders: Record<string, string>): string =>
  command.replace(/(?<![\w.])\/(data|out|in)(?=\/|\s|$)/g, (_match, mount: string) => {
    const folder = folders[mount];
    if (!folder) throw new Error(`no folder for /${mount} in: ${command}`);
    return folder;
  });

// .env.beta as the owner ends up with after pasting step 7 of the guide:
// copied from the example, then every `sed -i` line applied in order, with
// the guide's two host names and a fresh `openssl rand -hex N` for each
// secret. A line this reader does not know fails the test, so the guide
// cannot change the file in a way the test skips.
const guideDotenv = (): Map<string, string> => {
  const block = guideBlocks().find((text) => text.includes('cp .env.beta.example .env.beta'));
  if (!block) throw new Error(`${GUIDE} has no block that makes .env.beta`);
  const dotenv = parseDotenv(read('.env.beta.example'));
  const shell = new Map<string, string>();
  for (const line of block.trim().split('\n')) {
    if (/^(cd ~\/veil|cp \.env\.beta\.example \.env\.beta|chmod 600 \.env\.beta)$/.test(line)) {
      continue;
    }
    if (line.startsWith('grep ')) continue;
    const assignment = /^([A-Z_]+)=([a-z0-9.-]+)$/.exec(line);
    if (assignment) {
      shell.set(assignment[1], assignment[2]);
      continue;
    }
    const sed = /^sed -i "s\|\^([A-Z0-9_]+)=\.\*\|([A-Z0-9_]+)=(.*)\|" \.env\.beta$/.exec(line);
    if (!sed) throw new Error(`unexpected line in the guide's .env.beta block: ${line}`);
    const [, key, again, raw] = sed;
    expect(again).toBe(key);
    expect(dotenv.has(key)).toBe(true);
    const value = raw
      .replace(/\$\(openssl rand -hex (\d+)\)/g, (_match, bytes: string) =>
        randomBytes(Number(bytes)).toString('hex'),
      )
      .replace(/\$([A-Z_]+)/g, (_match, name: string) => {
        const set = shell.get(name);
        if (set === undefined) throw new Error(`${line} reads ${name} before the block sets it`);
        return set;
      });
    expect(value).not.toMatch(/[$`"'\\|]/);
    dotenv.set(key, value);
  }
  return dotenv;
};

// .env.beta as docs/android-beta-today.md step 2 fills it for the tunnel:
// every `replace` replaced, nothing else touched.
const tunnelDotenv = (): Map<string, string> => {
  const dotenv = parseDotenv(read('.env.beta.example'));
  dotenv.set('CLOUDFLARE_TUNNEL_TOKEN', `eyJ${randomBytes(30).toString('hex')}`);
  dotenv.set('VEIL_ALLOWED_ORIGINS', 'https://veil.example.com');
  dotenv.set('VEIL_S3_PUBLIC_ENDPOINT', 'https://veil-files.example.com');
  dotenv.set('VEIL_JWT_SECRET', randomBytes(32).toString('hex'));
  dotenv.set('VEIL_RETIRED_HANDLE_PEPPER', randomBytes(32).toString('hex'));
  dotenv.set('VEIL_MINIO_ROOT_PASSWORD', randomBytes(24).toString('hex'));
  return dotenv;
};

// infra/caddy/beta/start.sh run as the caddy container runs it: with only the
// environment compose hands that container, and a stand-in `caddy` on PATH
// that prints how it was started.
const stubDir = join(scratch, 'bin');
mkdirSync(stubDir);
writeFileSync(join(stubDir, 'caddy'), '#!/bin/sh\necho "caddy $*"\n');
chmodSync(join(stubDir, 'caddy'), 0o755);
const startCaddy = (env: Record<string, string>) => {
  const result = spawnSync('sh', [join(ROOT, START)], {
    env: { ...env, PATH: `${stubDir}:/usr/bin:/bin` },
    encoding: 'utf8',
  });
  return { status: result.status, stdout: result.stdout, stderr: result.stderr };
};
const STARTED = 'caddy run --config /etc/caddy/Caddyfile --adapter caddyfile\n';
const REFUSED =
  'veil-beta: Caddy did not start. Fix .env.beta, then run the start command in docs/vps-beta.md again.';

describe('docs/vps-beta.md + .env.beta.example + docker-compose.demo.yml (profile caddy)', () => {
  it("the guide's settings replace every placeholder and put the API behind Caddy", () => {
    const dotenv = guideDotenv();
    expect([...dotenv].filter(([, value]) => value === 'replace')).toEqual([]);
    expect(dotenv.get('VEIL_CLIENT_IP_SOURCE')).toBe('x-forwarded-for');
    expect(dotenv.get('VEIL_API_BIND_ADDRESS')).toBe('127.0.0.1');
    expect(dotenv.get('VEIL_DATA_BIND_ADDRESS')).toBe('127.0.0.1');
    expect(dotenv.get('VEIL_ALLOWED_ORIGINS')).toBe('https://veil.example.com');
    expect(dotenv.get('VEIL_S3_PUBLIC_ENDPOINT')).toBe('https://veil-files.example.com');
  });

  it('the api container reads the client address from X-Forwarded-For, one hop, in development mode', () => {
    const env = containerEnv('api', guideDotenv());
    // The demo stack never runs in production mode: that needs the audit.
    expect(env.VEIL_ENV).toBe('development');
    const parsed = envSchema.parse(env);
    expect(parsed.VEIL_CLIENT_IP_SOURCE).toBe('x-forwarded-for');
    expect(parsed.VEIL_TRUSTED_PROXY_HOPS).toBe(1);
    expect(parsed.VEIL_ALLOWED_ORIGINS).toBe('https://veil.example.com');
    expect(parsed.VEIL_S3_PUBLIC_ENDPOINT).toBe('https://veil-files.example.com');
    expect(parsed.VEIL_ENABLE_SWAGGER).toBe(false);
  });

  it('Caddy starts with what the guide writes', () => {
    expect(startCaddy(containerEnv('caddy', guideDotenv()))).toEqual({
      status: 0,
      stdout: STARTED,
      stderr: '',
    });
  });

  it('Caddy refuses the tunnel settings, which leave the client address to Cloudflare', () => {
    const result = startCaddy(containerEnv('caddy', tunnelDotenv()));
    expect(result.status).toBe(1);
    expect(result.stdout).toBe('');
    expect(result.stderr.trim().split('\n')).toEqual([
      "veil-beta: VEIL_CLIENT_IP_SOURCE is 'cf-connecting-ip'. Caddy is in front of the API, so set VEIL_CLIENT_IP_SOURCE=x-forwarded-for in .env.beta.",
      REFUSED,
    ]);
  });

  it('Caddy refuses host ports open past the firewall', () => {
    for (const key of ['VEIL_API_BIND_ADDRESS', 'VEIL_DATA_BIND_ADDRESS']) {
      for (const value of [undefined, '', '0.0.0.0', '::']) {
        const dotenv = guideDotenv();
        if (value === undefined) dotenv.delete(key);
        else dotenv.set(key, value);
        const result = startCaddy(containerEnv('caddy', dotenv));
        expect(result.status).toBe(1);
        expect(result.stdout).toBe('');
        expect(result.stderr).toContain(`veil-beta: ${key} is '${value || '0.0.0.0'}'.`);
      }
    }
  });

  it('Caddy refuses a site that is not https:// and a lowercase host name, or one site twice', () => {
    for (const key of ['VEIL_ALLOWED_ORIGINS', 'VEIL_S3_PUBLIC_ENDPOINT']) {
      for (const value of [
        '',
        'replace',
        'veil.example.com',
        'http://veil.example.com',
        'https://veil.example.com/',
        'https://veil.example.com/v1',
        'https://veil.example.com:8443',
        'https://Veil.example.com',
        'https://localhost',
        'https://.example.com',
        'https://veil..example.com',
        'https://veil.example.com.',
        'https://-veil.example.com',
        'https://veil.example.com-',
        'https://veil.example.com,https://other.example.com',
        'https://veil.example.com https://other.example.com',
        'https://*.example.com',
      ]) {
        const dotenv = guideDotenv();
        dotenv.set(key, value);
        const result = startCaddy(containerEnv('caddy', dotenv));
        expect({ value, status: result.status }).toEqual({ value, status: 1 });
        expect(result.stderr).toContain(`veil-beta: ${key} is '`);
      }
    }
    // What compose falls back to when the line is missing from .env.beta.
    const missing = guideDotenv();
    missing.delete('VEIL_ALLOWED_ORIGINS');
    missing.delete('VEIL_S3_PUBLIC_ENDPOINT');
    const fallback = startCaddy(containerEnv('caddy', missing));
    expect(fallback.status).toBe(1);
    expect(fallback.stderr).toContain("veil-beta: VEIL_ALLOWED_ORIGINS is '*'.");
    expect(fallback.stderr).toContain(
      "veil-beta: VEIL_S3_PUBLIC_ENDPOINT is 'http://localhost:9000'.",
    );

    const same = guideDotenv();
    same.set('VEIL_S3_PUBLIC_ENDPOINT', same.get('VEIL_ALLOWED_ORIGINS') ?? '');
    const twice = startCaddy(containerEnv('caddy', same));
    expect(twice.status).toBe(1);
    expect(twice.stderr).toContain(
      'veil-beta: VEIL_ALLOWED_ORIGINS and VEIL_S3_PUBLIC_ENDPOINT are the same.',
    );
  });

  it('Caddy names every wrong setting at once, and nothing else starts it', () => {
    const result = startCaddy({});
    expect(result.status).toBe(1);
    expect(result.stdout).toBe('');
    expect(
      result.stderr
        .trim()
        .split('\n')
        .map((line) => line.split(' is ')[0]),
    ).toEqual([
      'veil-beta: VEIL_CLIENT_IP_SOURCE',
      'veil-beta: VEIL_API_BIND_ADDRESS',
      'veil-beta: VEIL_DATA_BIND_ADDRESS',
      'veil-beta: VEIL_ALLOWED_ORIGINS',
      'veil-beta: VEIL_S3_PUBLIC_ENDPOINT',
      REFUSED,
    ]);
  });

  it('the caddy container is handed what the api and data services were handed', () => {
    const compose = read(COMPOSE);
    const api = serviceEnvironment(compose, 'api');
    const caddy = serviceEnvironment(compose, 'caddy');
    expect([...caddy.keys()].sort()).toEqual([
      'VEIL_ALLOWED_ORIGINS',
      'VEIL_API_BIND_ADDRESS',
      'VEIL_CLIENT_IP_SOURCE',
      'VEIL_DATA_BIND_ADDRESS',
      'VEIL_S3_PUBLIC_ENDPOINT',
    ]);
    for (const key of [
      'VEIL_ALLOWED_ORIGINS',
      'VEIL_S3_PUBLIC_ENDPOINT',
      'VEIL_CLIENT_IP_SOURCE',
    ]) {
      expect({ key, value: caddy.get(key) }).toEqual({ key, value: api.get(key) });
    }
    // The bind addresses are only in the published ports, with these defaults.
    const ports = (service: string) =>
      serviceLines(compose, service).filter((line) => /^ {6}- "\$\{VEIL_/.test(line));
    expect(ports('api')).toEqual([`      - "${caddy.get('VEIL_API_BIND_ADDRESS')}:3000:3000"`]);
    for (const service of ['postgres', 'redis', 'minio']) {
      const published = ports(service);
      expect(published.length).toBeGreaterThan(0);
      for (const line of published) {
        expect(line.startsWith(`      - "${caddy.get('VEIL_DATA_BIND_ADDRESS')}:`)).toBe(true);
      }
    }
    // And no other service publishes a port start.sh does not check.
    const published = compose
      .split('\n')
      .filter(
        (line) => /^ {6}- "/.test(line) && !/^ {6}- "\$\{VEIL_(API|DATA)_BIND_ADDRESS/.test(line),
      );
    expect(published).toEqual(['      - "80:80"', '      - "443:443"']);
  });

  it('runs Caddy from the beta files, after the API is healthy, with its keys in the external volume', () => {
    const caddy = serviceLines(read(COMPOSE), 'caddy').join('\n');
    expect(caddy).toMatch(/^ {4}profiles: \[caddy\]$/m);
    expect(caddy).toMatch(/^ {4}restart: unless-stopped$/m);
    expect(caddy).toMatch(/^ {4}entrypoint: \["\/bin\/sh", "\/etc\/caddy\/start\.sh"\]$/m);
    expect(caddy).toMatch(/^ {6}- \.\/infra\/caddy\/beta\/Caddyfile:\/etc\/caddy\/Caddyfile:ro$/m);
    expect(caddy).toMatch(/^ {6}- \.\/infra\/caddy\/beta\/start\.sh:\/etc\/caddy\/start\.sh:ro$/m);
    expect(caddy).toMatch(/^ {6}- veil_beta_caddy_data:\/data$/m);
    // Rotated as in docker-compose.prod.yml: the error log names client
    // addresses, and the server runs for months.
    expect(caddy).toMatch(
      /^ {4}logging:\n {6}driver: json-file\n {6}options: \{ max-size: "10m", max-file: "3" \}$/m,
    );
    expect(caddy).toMatch(
      /^ {4}depends_on:\n(?: {6}#.*\n)* {6}api:\n {8}condition: service_healthy$/m,
    );
    // Ending the test with `down -v` deletes accounts, not the key the pin
    // comes from: compose never removes an external volume.
    expect(read(COMPOSE)).toMatch(
      /^volumes:\n(?:.*\n)*? {2}veil_beta_caddy_data:\n {4}name: veil_beta_caddy_data\n {4}external: true$/m,
    );
    expect(read(GUIDE)).toContain('\ndocker volume create veil_beta_caddy_data\n');
  });

  it('the tunnel profile still runs cloudflared from the tunnel settings', () => {
    const cloudflared = serviceLines(read(COMPOSE), 'cloudflared').filter(
      (line) => !line.trim().startsWith('#'),
    );
    expect(cloudflared).toEqual([
      '  cloudflared:',
      '    image: cloudflare/cloudflared:2024.12.2',
      '    profiles: [tunnel]',
      '    restart: unless-stopped',
      '    command: tunnel --no-autoupdate run --token ${CLOUDFLARE_TUNNEL_TOKEN}',
      '    depends_on:',
      '      - api',
      '',
    ]);
    const env = containerEnv('api', tunnelDotenv());
    const parsed = envSchema.parse(env);
    expect(parsed.VEIL_CLIENT_IP_SOURCE).toBe('cf-connecting-ip');
    expect(env.VEIL_ENV).toBe('development');
  });
});

describe('docs/vps-beta.md commands', () => {
  const guide = read(GUIDE);
  const caddyImage = /^ {4}image: (caddy:\S+)$/m.exec(
    serviceLines(read(COMPOSE), 'caddy').join('\n'),
  );

  it('has the section the Play build docs link to', () => {
    expect(guide).toMatch(/^## Get the TLS pin$/m);
    expect(guide).toContain('`VEIL_BETA_TLS_PINS`');
  });

  it('runs every compose command on the beta stack with its settings and profile', () => {
    const commands = guideBlocks()
      .flatMap((block) => block.split('\n'))
      .concat([...guide.matchAll(/`(docker compose [^`]*)`/g)].map((match) => match[1]))
      .filter((line) => line.trim().startsWith('docker compose'));
    expect(commands.length).toBeGreaterThan(5);
    for (const command of commands) {
      expect(command.trim()).toMatch(
        /^docker compose --env-file \.env\.beta -f docker-compose\.demo\.yml --profile (caddy|tunnel) /,
      );
    }
    // The tunnel profile appears only where the PC server is stopped.
    expect(commands.filter((command) => command.includes('--profile tunnel'))).toEqual([
      'docker compose --env-file .env.beta -f docker-compose.demo.yml --profile tunnel down',
    ]);
  });

  it('caps every container log on the server before the stack starts', () => {
    const lines = guideBlocks().flatMap((block) => block.split('\n'));
    const line = lines.find((text) => text.endsWith(' | sudo tee /etc/docker/daemon.json'));
    expect(line).toBeDefined();
    const printf = (line ?? '').slice(0, -' | sudo tee /etc/docker/daemon.json'.length);
    const written = spawnSync('sh', ['-c', printf], { encoding: 'utf8' });
    expect(written.status).toBe(0);
    // Docker reads log-opts values as strings only.
    expect(JSON.parse(written.stdout)).toEqual({
      'log-driver': 'json-file',
      'log-opts': { 'max-size': '10m', 'max-file': '3' },
    });
    expect(lines[lines.indexOf(line ?? '') + 1]).toBe('sudo systemctl restart docker');
    expect(guide.indexOf('/etc/docker/daemon.json')).toBeLessThan(guide.indexOf('## 8. Start'));
  });

  it('warns that a certificate expired for two weeks takes the key with it', () => {
    // Caddy deletes a certificate expired for 14 days, with its key, at a
    // storage clean (infra/caddy/beta/Caddyfile sets that to once a year).
    const section = (heading: string): string => {
      const start = guide.indexOf(`\n${heading}\n`);
      expect(start).toBeGreaterThan(-1);
      const end = guide.indexOf('\n## ', start + 1);
      return guide.slice(start, end === -1 ? undefined : end);
    };
    const pin = section('## Get the TLS pin').replace(/\n> ?/g, '\n');
    expect(pin).toMatch(/- if the certificate runs out and stays expired for two weeks\./);
    expect(pin).toMatch(/at its first start and then at most once a year/);
    expect(pin).toMatch(/after\nevery update and every long stop/);
    const stop = section('## Stop, restart, reset');
    expect(stop).toMatch(
      /after a stop of more than two weeks, run the\n\[pin command\]\(#get-the-tls-pin\)/,
    );
    expect(stop).toContain(
      'docker compose --env-file .env.beta -f docker-compose.demo.yml --profile caddy stop api',
    );
    expect(read('infra/caddy/beta/Caddyfile')).toMatch(/^\tstorage_clean_interval 365d$/m);
  });

  it('updates Ubuntu, Docker and every image, not only the code', () => {
    const block = guideBlocks().find((text) => text.includes('\ngit pull\n'));
    expect(block?.trim().split('\n')).toEqual([
      'sudo apt update && sudo apt -y full-upgrade',
      'cd ~/veil',
      'git pull',
      'docker compose --env-file .env.beta -f docker-compose.demo.yml --profile caddy pull',
      'docker compose --env-file .env.beta -f docker-compose.demo.yml --profile caddy build --pull',
      'docker compose --env-file .env.beta -f docker-compose.demo.yml --profile caddy up -d',
    ]);
  });

  it('copies the keys with the Caddy image the stack runs', () => {
    expect(caddyImage).not.toBeNull();
    const images = [...guide.matchAll(/\bcaddy:[0-9][^\s"']*/g)].map((match) => match[0]);
    expect(images).toHaveLength(3);
    expect(new Set(images)).toEqual(new Set([caddyImage?.[1]]));
  });

  // A certificate and key as Caddy makes them by default (ECDSA P-256), and
  // the pin the app computes from that certificate: base64 SHA-256 of its
  // DER subjectPublicKeyInfo (apps/mobile/lib/src/core/network/pinned_http_client.dart).
  const keyFile = join(scratch, 'veil.example.com.key');
  const certFile = join(scratch, 'veil.example.com.crt');
  const made = spawnSync(
    'openssl',
    [
      'req',
      '-x509',
      '-newkey',
      'ec',
      '-pkeyopt',
      'ec_paramgen_curve:P-256',
      '-nodes',
      '-keyout',
      keyFile,
      '-out',
      certFile,
      '-subj',
      '/CN=veil.example.com',
      '-days',
      '1',
    ],
    { encoding: 'utf8' },
  );
  const appPin = (): string =>
    createHash('sha256')
      .update(
        new X509Certificate(readFileSync(certFile)).publicKey.export({
          type: 'spki',
          format: 'der',
        }),
      )
      .digest('base64');
  const pipeline = (command: string, input: string): string => {
    const result = spawnSync('sh', ['-c', command], { input, encoding: 'utf8' });
    expect(result.stderr).toBe('');
    expect(result.status).toBe(0);
    return result.stdout.trim();
  };
  const guideLine = (start: string): string => {
    const lines = guideBlocks()
      .flatMap((block) => block.split('\n'))
      .filter((line) => line.startsWith(start));
    expect(lines).toHaveLength(1);
    return lines[0];
  };

  it("the pin command prints the app's pin for the server's certificate", () => {
    expect(made.status).toBe(0);
    const command = guideLine('openssl s_client ');
    expect(command).toMatch(
      /^openssl s_client -connect veil\.example\.com:443 -servername veil\.example\.com <\/dev\/null 2>\/dev\/null \| /,
    );
    // What s_client prints: the handshake, then the leaf certificate.
    const handshake = `CONNECTED(00000003)\n---\nServer certificate\n${readFileSync(certFile, 'utf8')}subject=CN = veil.example.com\n---\n`;
    const pin = pipeline(command.slice(command.indexOf('| ') + 2), handshake);
    expect(pin).toMatch(/^[A-Za-z0-9+/]{43}=$/);
    expect(pin).toBe(appPin());
  });

  it('the key commands print the same pin from the key file, on the server and from the copy', () => {
    expect(made.status).toBe(0);
    const key = readFileSync(keyFile, 'utf8');
    const server = guideLine('docker run --rm -v veil_beta_caddy_data:/data:ro caddy:');
    expect(server).toContain(
      "sh -c 'cat /data/caddy/certificates/*/veil.example.com/veil.example.com.key' | ",
    );
    expect(pipeline(server.slice(server.indexOf("' | ") + 4), key)).toBe(appPin());

    const copy = guideLine('openssl pkey -in veil-tls-check/');
    const withFile = copy.replace(/^openssl pkey -in \S+ /, `openssl pkey -in ${keyFile} `);
    expect(withFile).not.toBe(copy);
    expect(pipeline(withFile, '')).toBe(appPin());
  });

  it("the copy holds both sites' keys and nothing else, and puts them back where Caddy and the check read them", () => {
    // Caddy's data volume as it looks once both certificates were issued.
    const data = join(scratch, 'data');
    const issuer = join(data, 'caddy/certificates/acme-v02.api.letsencrypt.org-directory');
    for (const host of ['veil.example.com', 'veil-files.example.com']) {
      mkdirSync(join(issuer, host), { recursive: true });
      writeFileSync(join(issuer, host, `${host}.key`), `${host} key\n`);
      writeFileSync(join(issuer, host, `${host}.crt`), `${host} certificate\n`);
      writeFileSync(join(issuer, host, `${host}.json`), '{}\n');
    }
    mkdirSync(join(data, 'caddy/acme/acme-v02.api.letsencrypt.org-directory/users/default'), {
      recursive: true,
    });
    writeFileSync(join(data, 'access.log'), '{}\n');
    const home = join(scratch, 'home');
    mkdirSync(home);

    // The guide's copy command, as the container runs it: /data is the
    // volume, /out the owner's home folder.
    const backup = guideLine('docker run --rm -v veil_beta_caddy_data:/data:ro -v "$HOME":/out ');
    const inner = /sh -c "(.*)"$/.exec(backup)?.[1];
    expect(inner).toBeDefined();
    const run = spawnSync('sh', ['-c', inFolders(inner ?? '', { data, out: home })], {
      encoding: 'utf8',
    });
    expect(run.stderr).toBe('');
    expect(run.status).toBe(0);
    const archive = join(home, 'veil-tls-keys.tar.gz');
    const listed = spawnSync('tar', ['-tzf', archive], { encoding: 'utf8' });
    expect(listed.stdout.trim().split('\n').sort()).toEqual([
      'caddy/certificates/acme-v02.api.letsencrypt.org-directory/veil-files.example.com/veil-files.example.com.key',
      'caddy/certificates/acme-v02.api.letsencrypt.org-directory/veil.example.com/veil.example.com.key',
    ]);

    // Put back into an empty volume, it lands where the server's key check
    // (and Caddy) reads it.
    const restoreLine = guideLine('docker run --rm -v veil_beta_caddy_data:/data -v "$HOME":/in ');
    const restoreCommand = /caddy:\S+ (tar .*)$/.exec(restoreLine)?.[1];
    expect(restoreCommand).toBe('tar -xzf /in/veil-tls-keys.tar.gz -C /data');
    const fresh = join(scratch, 'fresh');
    mkdirSync(fresh);
    const restored = spawnSync(
      'sh',
      ['-c', inFolders(restoreCommand ?? '', { data: fresh, in: home })],
      { encoding: 'utf8' },
    );
    expect(restored.status).toBe(0);
    const check = spawnSync(
      'sh',
      ['-c', `cat ${fresh}/caddy/certificates/*/veil.example.com/veil.example.com.key`],
      { encoding: 'utf8' },
    );
    expect(check.stdout).toBe('veil.example.com key\n');

    // Neither the copy nor a restored archive stays on the server.
    const rms = guideBlocks()
      .flatMap((block) => block.split('\n'))
      .filter((line) => line === 'rm ~/veil-tls-keys.tar.gz');
    expect(rms).toHaveLength(2);
    const restoreBlock = guideBlocks().find((block) => block.includes(restoreLine)) ?? '';
    expect(restoreBlock.trim().split('\n').at(-1)).toBe('rm ~/veil-tls-keys.tar.gz');
  });

  it("a spare key's pin is the pin of the certificate Caddy gets with it, and it goes back where Caddy reads it", () => {
    const pc = join(scratch, 'pc');
    mkdirSync(pc);
    // Made on the PC with the guide's command.
    const make = guideLine('openssl ecparam ');
    expect(make).toBe('openssl ecparam -name prime256v1 -genkey -noout -out veil-spare.key');
    const made = spawnSync('sh', ['-c', make], { cwd: pc, encoding: 'utf8' });
    expect(made.status).toBe(0);
    const spare = join(pc, 'veil-spare.key');
    // A P-256 key with a named curve, which Go (Caddy) can read.
    const key = createPrivateKey(readFileSync(spare));
    expect(key.asymmetricKeyType).toBe('ec');
    expect(key.asymmetricKeyDetails?.namedCurve).toBe('prime256v1');
    expect(readFileSync(spare, 'utf8')).toMatch(/^-----BEGIN EC PRIVATE KEY-----\n/);
    expect(readFileSync(spare, 'utf8')).not.toContain('EC PARAMETERS');

    // Its pin, by the guide's command, is the one the app computes from a
    // certificate for that key.
    const pinLine = guideLine('openssl pkey -in veil-spare.key ');
    const pinned = spawnSync('sh', ['-c', pinLine], { cwd: pc, encoding: 'utf8' });
    expect(pinned.status).toBe(0);
    const certificate = join(pc, 'spare.crt');
    const issued = spawnSync(
      'openssl',
      [
        'req',
        '-x509',
        '-key',
        spare,
        '-out',
        certificate,
        '-subj',
        '/CN=veil.example.com',
        '-days',
        '1',
      ],
      { encoding: 'utf8' },
    );
    expect(issued.status).toBe(0);
    const certificatePin = createHash('sha256')
      .update(
        new X509Certificate(readFileSync(certificate)).publicKey.export({
          type: 'spki',
          format: 'der',
        }),
      )
      .digest('base64');
    expect(pinned.stdout.trim()).toBe(certificatePin);

    // Packed on the server with the guide's lines, it is the archive the
    // restore command reads, holding the API site's key and nothing else.
    const home = join(scratch, 'spare-home');
    mkdirSync(home);
    writeFileSync(join(home, 'veil-spare.key'), readFileSync(spare));
    const pack = guideBlocks().find((block) => block.includes('~/veil-spare/caddy/')) ?? '';
    const lines = pack.trim().split('\n');
    expect(lines).toHaveLength(4);
    expect(lines[3]).toBe('rm -r ~/veil-spare');
    const packed = spawnSync('sh', ['-c', `set -e\n${pack}`], {
      env: { PATH: '/usr/bin:/bin', HOME: home },
      encoding: 'utf8',
    });
    expect(packed.stderr).toBe('');
    expect(packed.status).toBe(0);
    const archive = join(home, 'veil-tls-keys.tar.gz');
    const listed = spawnSync('tar', ['-tzf', archive], { encoding: 'utf8' });
    expect(
      listed.stdout
        .trim()
        .split('\n')
        .filter((entry) => !entry.endsWith('/')),
    ).toEqual([
      'caddy/certificates/acme-v02.api.letsencrypt.org-directory/veil.example.com/veil.example.com.key',
    ]);
    const restoreLine = guideLine('docker run --rm -v veil_beta_caddy_data:/data -v "$HOME":/in ');
    const restoreCommand = /caddy:\S+ (tar .*)$/.exec(restoreLine)?.[1] ?? '';
    const volume = join(scratch, 'spare-volume');
    mkdirSync(volume);
    const restored = spawnSync(
      'sh',
      ['-c', inFolders(restoreCommand, { data: volume, in: home })],
      {
        encoding: 'utf8',
      },
    );
    expect(restored.status).toBe(0);
    // The server's key check then prints the spare's pin.
    const server = guideLine('docker run --rm -v veil_beta_caddy_data:/data:ro caddy:');
    const fromVolume = spawnSync(
      'sh',
      [
        '-c',
        `cat ${volume}/caddy/certificates/*/veil.example.com/veil.example.com.key | ${server.slice(server.indexOf("' | ") + 4)}`,
      ],
      { encoding: 'utf8' },
    );
    expect(fromVolume.status).toBe(0);
    expect(fromVolume.stdout.trim()).toBe(certificatePin);
  });
});
