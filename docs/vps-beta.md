# Run the Veil beta on a rented server

This guide moves the Veil test server off your PC and onto a small rented
Linux server (a VPS). The server runs all the time, whether your PC is on or
not. Caddy, a web server, gets a free https certificate for it from Let's
Encrypt and keeps the same TLS key every time it renews that certificate.
That fixed key is what a Google Play build checks for ("pins") before it
talks to the server. Plan for about two hours. You type the commands below
in a terminal; each one is shown in full.

If you have not run Veil before, read [android-beta-today.md](android-beta-today.md)
first: it explains the app side, the beta key and how testers install the
app. This guide only changes where the server runs.

## Read this first

- **This is a private test** for a few people you invite. It is not a public
  release.
- **The encryption has not been audited** by an outside firm yet. Do not use
  Veil for anything that must stay secret.
- **The server runs in development mode.** A production server refuses to
  start until an outside audit is done and attested, so this setup uses the
  mode meant for testing. Caddy adds the HSTS header in front of it, but the
  server still accepts the test-only message formats that a production server
  refuses. For a production server after the audit, see
  [vps-deploy-runbook.md](vps-deploy-runbook.md) instead.
- **Your two addresses become public.** Let's Encrypt publishes every
  certificate it issues in public certificate transparency logs, so anyone
  can find your two host names there. Anyone who has the address and the app
  can make an account on your server. Give the app only to the testers you
  invited, and pick host names that do not name you.
- **The TLS key is what the app trusts.** If the server loses it, every
  installed copy of a build that pins it stops connecting until each tester
  installs a new build. [Keep a private copy](#keep-a-copy-of-the-key).
- **You look after the server.** It is on the internet day and night. Step 4
  locks it down and turns on automatic security updates. Do not skip it.
- **There is no account recovery.** If a tester loses the phone, resets it,
  uninstalls the app or clears its storage, that account is gone.

## What you need

- A PC with a terminal: **Terminal** on a Mac, **Git Bash** on Windows (it
  comes with Git). Both have `ssh` and `openssl`.
- A domain name on Cloudflare (a free account is enough). Another DNS
  provider works too; the steps name Cloudflare's screens.
- About $6 to $20 a month for the server ([Costs](#costs)).
- This repository on GitHub, with admin access to it.

Below, `veil.example.com` and `veil-files.example.com` stand for your two
addresses, `203.0.113.10` for your server's IP address and
`YOUR-GITHUB-NAME/Veil` for your repository. Use your own everywhere you see
them.

## 1. Make an SSH key (your PC)

An SSH key lets you log in to the server without a password. In your
terminal:

```bash
ssh-keygen -t ed25519 -C veil-server
```

Press Enter to keep the suggested file. Then type a passphrase twice and
remember it. If it says the file already exists, answer `n` and use the key
you have. Show the public half:

```bash
cat ~/.ssh/id_ed25519.pub
```

The one line it prints, starting with `ssh-ed25519`, is what you give the
provider in step 2. Never give anyone the file without `.pub`.

## 2. Rent the server

Pick a plan with at least **2 vCPU, 2 GB of memory and a 40 GB SSD**, running
**Ubuntu 24.04 LTS** on an x86 (Intel or AMD) processor. Do not pick Arm: not
every image the server uses is known to run on it.

| Provider | Plan | About |
| --- | --- | --- |
| Hetzner Cloud | CX23 (2 vCPU, 4 GB, 40 GB) | €6 a month with an IPv4 address |
| Vultr | Cloud Compute, Regular Performance, 2 vCPU, 2 GB | $15 a month |
| DigitalOcean | Basic Droplet, 2 vCPU, 2 GB | $18 a month |

These are prices seen in late 2026, before tax. They change, and cheap plans
sometimes sell out, so check the provider's price page. Any plan of at least
this size works.

When you create the server:

- **Image:** Ubuntu 24.04 LTS.
- **Location:** close to your testers.
- **SSH key:** add the line from step 1. Do not set a root password.
- **Public IPv4 address:** on.
- **Backups and snapshots:** off. They would keep copies of deleted accounts
  and expired messages after Veil has deleted them.
- **Provider firewall:** optional. If you use one, allow TCP ports 22, 80
  and 443 only.

Write down the server's IPv4 address.

## 3. Point two names at the server (Cloudflare)

In the Cloudflare dashboard, open your domain, then **DNS > Records**, and add
two records:

| Type | Name | IPv4 address | Proxy status |
| --- | --- | --- | --- |
| A | `veil` | `203.0.113.10` | DNS only |
| A | `veil-files` | `203.0.113.10` | DNS only |

**Proxy status must be DNS only** (a grey cloud, not an orange one). With the
orange cloud, Cloudflare answers the phones with its own certificate and
reads every request before passing it on. The app would then see
Cloudflare's key, not yours, and a pinned build would refuse to connect. With
the grey cloud the phones talk straight to your server, and only your server
holds the key.

The first name is the app's server. The second carries encrypted photos and
files. If either name already exists as a `CNAME` record from a Cloudflare
Tunnel, read [Moving from the PC server](#moving-from-the-pc-server) first.

Check it on your PC after a few minutes:

```bash
nslookup veil.example.com
nslookup veil-files.example.com
```

Both must show your server's address.

## 4. Lock the server down

### Log in

```bash
ssh root@203.0.113.10
```

The first time, type `yes` to trust the server. Bring everything up to date:

```bash
apt update && apt -y full-upgrade
```

If a screen asks which services to restart, press Enter.

### Make your own user

Logging in as root is turned off below, so make a user named `veil` that can
use `sudo`. `adduser` asks for a password (you need it for `sudo`); press
Enter for the other questions.

```bash
adduser veil
usermod -aG sudo veil
install -d -m 700 -o veil -g veil /home/veil/.ssh
install -m 600 -o veil -g veil /root/.ssh/authorized_keys /home/veil/.ssh/authorized_keys
```

Leave this terminal open. Open a second terminal on your PC and check that
the new user works:

```bash
ssh veil@203.0.113.10
sudo whoami
```

`sudo whoami` asks for the `veil` password and prints `root`.

### Turn off password and root logins

Back in the first terminal (still root):

```bash
printf '%s\n' 'PermitRootLogin no' 'PasswordAuthentication no' 'KbdInteractiveAuthentication no' > /etc/ssh/sshd_config.d/01-veil.conf
sshd -t && sshd -T | grep -Ei '^(permitrootlogin|passwordauthentication|kbdinteractiveauthentication) '
systemctl restart ssh
```

The second line prints the three settings, each with `no`. SSH uses the first
value it reads, and it reads the files in that folder in name order, so `01`
comes before anything the provider's image put there.

Open one more terminal on your PC: `ssh veil@203.0.113.10` must still work,
and `ssh root@203.0.113.10` must now say `Permission denied`. Then close the
root terminal. From here on, log in as `veil`.

### Firewall

```bash
sudo ufw allow 22/tcp
sudo ufw allow 80/tcp
sudo ufw allow 443/tcp
sudo ufw enable
sudo ufw status verbose
```

Answer `y` when `ufw enable` warns about SSH. The status lists 22, 80 and 443
as `ALLOW IN`. Port 22 is SSH. Ports 80 and 443 are Caddy: Let's Encrypt
checks the server on them, and the app uses 443.

Docker opens the ports its containers publish without asking ufw. That is
why `.env.beta` (step 7) ties every port except 80 and 443 to `127.0.0.1`,
and why Caddy refuses to start if it does not.

### Automatic security updates

Ubuntu installs security updates by itself. Make sure it does, and let it
restart the server at 04:00 when an update needs a restart:

```bash
sudo apt install -y unattended-upgrades
printf '%s\n' 'Unattended-Upgrade::Automatic-Reboot "true";' 'Unattended-Upgrade::Automatic-Reboot-Time "04:00";' | sudo tee /etc/apt/apt.conf.d/52veil-reboot
apt-config dump | grep -E 'Periodic::Unattended-Upgrade|Automatic-Reboot'
```

The last command prints `APT::Periodic::Unattended-Upgrade "1";` and the two
reboot lines. If the `"1"` line is missing, run
`sudo dpkg-reconfigure -plow unattended-upgrades` and answer **Yes**. 04:00
is the server's own time, usually UTC: `timedatectl` shows it. Pick another
time in the file if 04:00 is when your testers are awake.

## 5. Install Docker

These are Docker's own commands for Ubuntu
(docs.docker.com/engine/install/ubuntu). Paste the whole block:

```bash
sudo apt update
sudo apt install -y ca-certificates curl git
sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
sudo chmod a+r /etc/apt/keyrings/docker.asc
sudo tee /etc/apt/sources.list.d/docker.sources <<EOF
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: $(. /etc/os-release && echo "${UBUNTU_CODENAME:-$VERSION_CODENAME}")
Components: stable
Architectures: $(dpkg --print-architecture)
Signed-By: /etc/apt/keyrings/docker.asc
EOF
sudo apt update
sudo apt install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
sudo usermod -aG docker veil
exit
```

`exit` logs you out so the last line takes effect. Log in again
(`ssh veil@203.0.113.10`) and check:

```bash
docker run --rm hello-world
```

It prints `Hello from Docker!`. Being in the `docker` group is as good as
being root on this server, which is fine while you are the only one who logs
in.

## 6. Get the code

If your repository is public:

```bash
cd ~
git clone https://github.com/YOUR-GITHUB-NAME/Veil.git veil
cd veil
git checkout main
```

If it is private, give the server a read-only deploy key instead:

```bash
ssh-keygen -t ed25519 -f ~/.ssh/veil_deploy -N '' -C veil-server-deploy
cat ~/.ssh/veil_deploy.pub
```

On GitHub, open the repository's **Settings > Deploy keys > Add deploy
key**, paste that line, leave **Allow write access** off and save. Then:

```bash
cd ~
GIT_SSH_COMMAND='ssh -i ~/.ssh/veil_deploy -o IdentitiesOnly=yes' git clone git@github.com:YOUR-GITHUB-NAME/Veil.git veil
cd veil
git config core.sshCommand 'ssh -i ~/.ssh/veil_deploy -o IdentitiesOnly=yes'
git checkout main
```

The first time, type `yes` to trust github.com.

## 7. Fill in the settings

The settings live in `.env.beta`, which git ignores. Change the two host
names in the `VEIL_HOST=` and `FILES_HOST=` lines to yours (lowercase, no
`https://`), then paste the whole block:

```bash
cd ~/veil
cp .env.beta.example .env.beta
chmod 600 .env.beta
VEIL_HOST=veil.example.com
FILES_HOST=veil-files.example.com
sed -i "s|^CLOUDFLARE_TUNNEL_TOKEN=.*|CLOUDFLARE_TUNNEL_TOKEN=unused|" .env.beta
sed -i "s|^VEIL_ALLOWED_ORIGINS=.*|VEIL_ALLOWED_ORIGINS=https://$VEIL_HOST|" .env.beta
sed -i "s|^VEIL_S3_PUBLIC_ENDPOINT=.*|VEIL_S3_PUBLIC_ENDPOINT=https://$FILES_HOST|" .env.beta
sed -i "s|^VEIL_JWT_SECRET=.*|VEIL_JWT_SECRET=$(openssl rand -hex 32)|" .env.beta
sed -i "s|^VEIL_RETIRED_HANDLE_PEPPER=.*|VEIL_RETIRED_HANDLE_PEPPER=$(openssl rand -hex 32)|" .env.beta
sed -i "s|^VEIL_MINIO_ROOT_PASSWORD=.*|VEIL_MINIO_ROOT_PASSWORD=$(openssl rand -hex 24)|" .env.beta
sed -i "s|^VEIL_CLIENT_IP_SOURCE=.*|VEIL_CLIENT_IP_SOURCE=x-forwarded-for|" .env.beta
grep -n '=replace' .env.beta
grep -E '^(VEIL_ALLOWED_ORIGINS|VEIL_S3_PUBLIC_ENDPOINT|VEIL_CLIENT_IP_SOURCE|VEIL_API_BIND_ADDRESS|VEIL_DATA_BIND_ADDRESS)=' .env.beta
```

The first `grep` prints nothing. The second prints your two addresses with
`https://`, `VEIL_CLIENT_IP_SOURCE=x-forwarded-for`, and `127.0.0.1` twice.

What changed from the PC setup: there is no tunnel token, and the server
reads each tester's address from the `X-Forwarded-For` header that Caddy
writes. It uses the address to limit how many requests one person can make
in a short time; with the wrong setting, all testers would share one limit.
Caddy refuses to start if any of these lines is wrong, and its log
says which one.

## 8. Start the server

```bash
docker volume create veil_beta_caddy_data
docker compose --env-file .env.beta -f docker-compose.demo.yml --profile caddy up -d --build
```

The first line makes the place where Caddy keeps its TLS keys, once. It is
kept apart from the rest so that resetting the server never deletes the key.
If you have a copy of the key from an earlier server, put it back now, before
the second line: see [Put the key back](#put-the-key-back).

The first start takes several minutes. Caddy starts once the API is ready,
then asks Let's Encrypt for the two certificates, which can take another
minute. Then check it:

```bash
docker compose --env-file .env.beta -f docker-compose.demo.yml --profile caddy ps
curl -fsS https://veil.example.com/v1/health
curl -fsS -o /dev/null -w '%{http_code}\n' https://veil-files.example.com/minio/health/live
ss -tln | grep -E ':(80|443|3000|5432|6379|9000|9001) '
```

- `ps` lists postgres, redis, minio, api and caddy as running.
- The first `curl` prints a line starting with `{"status":"ok"`. The second
  prints `200`.
- `ss` shows ports 80 and 443 on `0.0.0.0` (and `[::]`), and 3000, 5432,
  6379, 9000 and 9001 only on `127.0.0.1`. If any of those five shows
  `0.0.0.0`, stop the server ([Stop, restart, reset](#stop-restart-reset))
  and check `.env.beta`.

The web version is now at `https://veil.example.com/demo/`.

## Get the TLS pin

The pin is a short fingerprint of the server's TLS key. On your PC (or on the
server), run:

```bash
openssl s_client -connect veil.example.com:443 -servername veil.example.com </dev/null 2>/dev/null | openssl x509 -pubkey -noout | openssl pkey -pubin -outform der | openssl dgst -sha256 -binary | openssl enc -base64
```

It prints 44 characters ending in `=`. The pin is `spki:` followed by them,
for example `spki:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=` (yours is
different). Only the first address, the app's server, needs a pin here.

On GitHub, open the repository's **Settings > Secrets and variables >
Actions**, then the **Variables** tab, and add a repository variable:

| Name | Value |
| --- | --- |
| `VEIL_BETA_TLS_PINS` | `spki:` and the 44 characters, with no spaces |

The Google Play build reads it: see [play-store-release.md](play-store-release.md).

> **Warning: a new key locks out every installed copy.** A build with this pin
> talks only to a server that holds this exact key. Caddy keeps the key when
> it renews the certificate, so renewals change nothing. The key does change
> if the `veil_beta_caddy_data` volume is deleted, if the server is deleted
> or rebuilt without [putting the key back](#put-the-key-back), or if you
> change the host name. Then every installed copy says "The server's
> certificate isn't the one this app trusts." and cannot connect until each
> tester installs a new build with the new pin. So keep a private copy of the
> key, as below, and run the pin command again after every update: it must
> print the same 44 characters.

## Keep a copy of the key

Make the copy once, after the first start. The key does not change on
renewal, so one copy is enough (make a new one if you ever change the host
names). On the server:

```bash
docker run --rm -v veil_beta_caddy_data:/data:ro -v "$HOME":/out caddy:2.11.9-alpine sh -c "cd /data && tar -czf /out/veil-tls-keys.tar.gz caddy/certificates/*/*/*.key && chown $(id -u):$(id -g) /out/veil-tls-keys.tar.gz && chmod 600 /out/veil-tls-keys.tar.gz"
```

This puts the TLS keys of both addresses, and nothing else, in
`veil-tls-keys.tar.gz` in your home folder. Copy it to your PC, in a new
terminal there:

```bash
scp veil@203.0.113.10:veil-tls-keys.tar.gz .
```

Check that the copy matches the pin, on your PC:

```bash
mkdir veil-tls-check && tar -xzf veil-tls-keys.tar.gz -C veil-tls-check
openssl pkey -in veil-tls-check/caddy/certificates/*/veil.example.com/veil.example.com.key -pubout -outform der | openssl dgst -sha256 -binary | openssl enc -base64
rm -r veil-tls-check
```

It prints the same 44 characters as the pin. Keep `veil-tls-keys.tar.gz`
somewhere private and safe: a password manager that stores files, or an
encrypted USB stick. Not in the repository, not in email, not in a shared
folder. Someone with this file who could also take over your DNS records could
pretend to be your server.

To check the key the server is using right now, without the certificate, run
this on the server. It prints the pin's 44 characters too:

```bash
docker run --rm -v veil_beta_caddy_data:/data:ro caddy:2.11.9-alpine sh -c 'cat /data/caddy/certificates/*/veil.example.com/veil.example.com.key' | openssl pkey -pubout -outform der | openssl dgst -sha256 -binary | openssl enc -base64
```

### Put the key back

On a new server, or after the volume was lost, do this after step 7 and
before the start command in step 8. Copy the file up from your PC:

```bash
scp veil-tls-keys.tar.gz veil@203.0.113.10:
```

Then on the server:

```bash
docker volume create veil_beta_caddy_data
docker run --rm -v veil_beta_caddy_data:/data -v "$HOME":/in caddy:2.11.9-alpine tar -xzf /in/veil-tls-keys.tar.gz -C /data
```

Start the server as in step 8. Caddy finds the key and gets new certificates
for it. Run the pin command: it prints the same pin as before.

If Caddy already started on the new server and made a new key, remove it
first, then run the two commands above and start again:

```bash
docker compose --env-file .env.beta -f docker-compose.demo.yml --profile caddy rm -sf caddy
docker volume rm veil_beta_caddy_data
```

Do not repeat this many times in a week: Let's Encrypt limits how many
certificates it issues for the same names.

## 9. Point the app at the server

Follow step 3 of [android-beta-today.md](android-beta-today.md#3-build-the-app-github)
with your two addresses here:

| Name | Value |
| --- | --- |
| `VEIL_BETA_API_BASE_URL` | `https://veil.example.com/v1` |
| `VEIL_BETA_REALTIME_URL` | `https://veil.example.com` |

The APK from **Run workflow** works with this server as it is. A Google Play
build also needs `VEIL_BETA_TLS_PINS` from [Get the TLS pin](#get-the-tls-pin).

## Moving from the PC server

Accounts, contacts and chats do not move from the PC server to the new one.
There is no export, on purpose. Every tester signs up again.

1. Tell your testers before you switch.
2. Choose the names. New names (for example `chat.example.com` and
   `chat-files.example.com`) are simplest: the PC server keeps running until
   the new one works. To keep the same two names, the PC server stops first,
   so the test pauses until the new server works.
3. Stop the PC server: now if you keep the names, once the new server works
   if not. On the PC, in the repository folder:

   ```bash
   docker compose --env-file .env.beta -f docker-compose.demo.yml --profile tunnel down
   ```

   Once nobody needs it any more, run the same command with `-v` at the end to
   delete its accounts and messages. To keep the names, also remove them from
   the tunnel: in the Cloudflare Zero Trust dashboard, delete the tunnel
   (**Networks > Tunnels**, newer dashboards: **Networks > Connectors >
   Cloudflare Tunnels**, then `veil-beta` and **Delete**), and under
   **DNS > Records** delete the two `CNAME` records it made if they are still
   there.
4. Set up the new server with steps 1 to 8 of this guide.
5. Do step 9: set the variables to the new addresses, build, and send the
   new APK to your testers. With the beta key, it installs over the old app
   as in [Updating the app](android-beta-today.md#updating-the-app). If you
   kept the names, the variables are already right and the installed app
   reaches the new server as it is.
6. The first time the app reaches the new server, it signs out, because that
   server has never seen the account. Each tester signs up again. Every handle
   is free on the new server.

## Updating the server

When a fix lands on `main`, on the server:

```bash
cd ~/veil
git pull
docker compose --env-file .env.beta -f docker-compose.demo.yml --profile caddy up -d --build
```

Then run the two `curl` lines from step 8 and the pin command: the pin must
be the same as before. If an update added a setting, this prints its name;
copy that line from `.env.beta.example` into `.env.beta` and start again:

```bash
diff <(grep -o '^[A-Z0-9_]*=' .env.beta.example) <(grep -o '^[A-Z0-9_]*=' .env.beta)
```

Old images pile up over time. `docker image prune` deletes the unused ones
and nothing else.

## Reboots

After an automatic security update that needs it, the server restarts itself
at the time you set in step 4. Docker starts with the server and starts the
containers again. To restart by hand, run `sudo reboot`, wait a minute and
log in again. Either way, check with the `ps` and `curl` lines from step 8.
While the server is down, messages wait on the phones and are sent when it
answers again.

## Stop, restart, reset

On the server, in `~/veil`:

```bash
# Stop. Accounts and messages stay.
docker compose --env-file .env.beta -f docker-compose.demo.yml --profile caddy down
# Start again, also after you change .env.beta.
docker compose --env-file .env.beta -f docker-compose.demo.yml --profile caddy up -d
```

Adding `-v` to the stop command deletes every account and message on the
server. The TLS key stays: its volume is kept apart, and `down -v` leaves it
alone. Each tester's app then signs itself out the next time it reaches the
server, and the tester signs up again.

Never run `docker volume rm veil_beta_caddy_data` or `docker volume prune -a`
unless you mean to throw the key away and have a copy.

When the test is over: delete the server at the provider (this deletes
everything on it, the key included), delete the two DNS records, and delete
the GitHub variables and secrets. While the variables are set, every build of
this repository makes an app for your server.

## Costs

- **Server:** about €6 to $20 a month (step 2). Most providers keep billing a
  stopped server; only deleting it stops the bill.
- **Domain:** about $10 to $20 a year for a common ending such as `.com`.
- **Certificates and DNS:** free (Let's Encrypt, Cloudflare).
- **GitHub Actions:** free for a public repository. A private one uses the
  build minutes included in your GitHub plan.
- **Traffic:** these plans include several terabytes a month. A small test
  uses a tiny part of that.

## If something is wrong

- **`ps` shows caddy restarting:** run
  `docker compose --env-file .env.beta -f docker-compose.demo.yml --profile caddy logs caddy --tail=30`.
  Lines starting with `veil-beta:` name the `.env.beta` line to fix. Fix it
  and run the start command from step 8 again.
- **`curl` fails with a certificate error, or Caddy's log mentions a
  challenge or an error getting a certificate:** check the names
  (`nslookup` on your PC shows the server's address), that both records are
  **DNS only**, and that ports 80 and 443 are open in ufw and in the
  provider's firewall. Caddy tries again by itself; after a fix, give it a few
  minutes.
- **The api keeps restarting:** read
  `docker compose --env-file .env.beta -f docker-compose.demo.yml --profile caddy logs api --tail=50`
  and check `.env.beta` (`grep -n '=replace' .env.beta` prints nothing).
- **The build stops with `Killed` or exit code 137:** the server ran out of
  memory. Move to a plan with 4 GB in the provider's dashboard (a resize), or
  add a swap file:

  ```bash
  sudo fallocate -l 2G /swapfile
  sudo chmod 600 /swapfile
  sudo mkswap /swapfile
  sudo swapon /swapfile
  echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab
  ```

  Then run the start command from step 8 again.
- **The app says "The server's certificate isn't the one this app
  trusts.":** the server's key no longer matches the pin in the build. Run the
  pin command. If it prints something other than `VEIL_BETA_TLS_PINS`, put
  your copy of the key back ([Put the key back](#put-the-key-back)). Without
  a copy, set `VEIL_BETA_TLS_PINS` to the new pin, build again, and have every
  tester install the new build.
- **The app says "Couldn't start":** the build has a bad server address.
  Check the variables from step 9 and build again.
- **The disk is full:** `df -h /` shows it. `docker image prune` frees space
  from old images.
