# Try Veil on an Android phone today

This guide gets Veil onto your Android phone and a few friends' phones today.
Your PC runs the server. Cloudflare gives it a public https address. GitHub
builds the Android app for that address. You do not need Flutter or Android
Studio. Plan for about an hour. There is no iPhone build yet.

To run the server on a rented machine (a VPS) instead of your PC, so it keeps
running when the PC is off and a Google Play build can pin its key, follow
[vps-beta.md](vps-beta.md) for the server, then come back for step 3.

## Read this first

- **This is a private test** for a few people you invite. It is not a public
  release.
- **The encryption has not been audited** by an outside firm yet. Do not use
  Veil for anything that must stay secret.
- **The server runs in development mode.** A production server refuses to
  start until an outside audit is done and attested, so this setup uses the
  mode meant for testing. That mode leaves out some production protections,
  for example the HSTS header and the check that refuses test-only message
  formats.
- **Keep the address to yourselves.** Anyone who has your tunnel address can
  make an account on your server. Give the address and the app only to the
  testers you invited, never in public. If your GitHub repository is public,
  anyone signed in to GitHub can see the address in the build log and
  download the APK itself for 7 days.
- **The app is a test build.** Built without the beta key from step 3, it is
  debuggable: someone with a tester's unlocked phone, a cable and developer
  tools can copy the app's keys and messages. With the key it is not. Either
  way, keep **USB debugging** (in Developer options) off.
- **There is no account recovery.** If a tester loses the phone, resets it,
  uninstalls the app or clears its storage, that account is gone.

## What you need

- A PC with Docker (Docker Desktop on Windows or Mac) and Git. On Windows, run
  the commands below in Git Bash, which comes with Git.
- This repository on GitHub, and a copy of it on the PC. Everything is on
  the `main` branch.
- A PC that stays awake for the whole test: while it sleeps, Veil stops
  working. On Windows, open **Settings > System > Power** (**Power & battery**
  on a laptop, **Power & sleep** on Windows 10) and set sleep to **Never**. On
  a Mac laptop, open **System Settings > Battery > Options**, turn on
  **Prevent automatic sleeping on power adapter when the display is off** and
  keep it plugged in. On a desktop Mac, open **System Settings > Energy** and
  turn on **Prevent automatic sleeping when the display is off**.
- A free Cloudflare account with a domain name on it. Any cheap domain works.
  A domain bought through Cloudflare is ready at once. Moving a domain you
  already own to Cloudflare means changing its nameservers, which can take
  hours. No domain? See [No domain](#no-domain-quick-tunnel) at the end.
- An Android phone for you and one for each friend.
- Admin access to this repository on GitHub.

Below, `veil.example.com` and `veil-files.example.com` stand for your two
addresses. Use your own domain everywhere you see them.

## 1. Make the tunnel (Cloudflare)

1. Open the Cloudflare Zero Trust dashboard (one.dash.cloudflare.com) and go
   to **Networks > Tunnels** (newer dashboards: **Networks > Connectors >
   Cloudflare Tunnels**), then **Create a tunnel > Cloudflared**. Name it
   `veil-beta`.
2. On the install screen choose **Docker** and copy the token: the long text
   after `--token`, starting with `eyJ`. You need it in step 2.
3. Add two public hostnames (newer dashboards call them published
   application routes):

   | Hostname | Service type | URL |
   | --- | --- | --- |
   | `veil.example.com` | HTTP | `api:3000` |
   | `veil-files.example.com` | HTTP | `minio:9000` |

   The first is the app's server. The second carries encrypted photos and
   files. Keep both one level under your domain (`veil-files.example.com`,
   not `files.veil.example.com`): Cloudflare's free certificate covers only
   one level.

## 2. Start the server (your PC)

In your copy of this repository:

```bash
git fetch origin
git checkout main
git pull
cp .env.beta.example .env.beta
```

Open `.env.beta` in a text editor and replace every `replace`:

- `CLOUDFLARE_TUNNEL_TOKEN`: the token from step 1.
- `VEIL_ALLOWED_ORIGINS`: `https://veil.example.com`
- `VEIL_S3_PUBLIC_ENDPOINT`: `https://veil-files.example.com`
- `VEIL_JWT_SECRET` and `VEIL_RETIRED_HANDLE_PEPPER`: run `openssl rand -hex 32`
  twice and paste one result into each.
- `VEIL_MINIO_ROOT_PASSWORD`: the result of `openssl rand -hex 24`.

`grep -n '=replace' .env.beta` must print nothing. Then start everything:

```bash
docker compose --env-file .env.beta -f docker-compose.demo.yml --profile tunnel up -d --build
```

The first start takes a few minutes. Then check it:

```bash
docker compose --env-file .env.beta -f docker-compose.demo.yml ps
curl -fsS https://veil.example.com/v1/health
curl -fsS -o /dev/null -w '%{http_code}\n' https://veil-files.example.com/minio/health/live
```

`ps` lists postgres, redis, minio, api and cloudflared as running. The first
`curl` prints a line starting with `{"status":"ok"`. The second prints `200`.

## 3. Build the app (GitHub)

1. On GitHub, open the repository's **Settings > Secrets and variables >
   Actions**, then the **Variables** tab, and add two repository variables:

   | Name | Value |
   | --- | --- |
   | `VEIL_BETA_API_BASE_URL` | `https://veil.example.com/v1` |
   | `VEIL_BETA_REALTIME_URL` | `https://veil.example.com` |

   No slash at the end. The build stops with an error if either one looks
   wrong.
2. Make the beta key, once, before anyone installs the app. Every build from
   **Run workflow** or a push to `main` is then signed with it, so a newer APK
   installs over the old app and keeps the account. Pull request builds never
   are. Without the key, GitHub signs each build with a throwaway key, and an
   update means uninstalling, which deletes the account. On the PC, in Git
   Bash (Terminal on a Mac), run:

   ```bash
   cd ~
   export VEIL_BETA_PASSWORD=$(openssl rand -hex 24)
   printf '%s' "$VEIL_BETA_PASSWORD" > veil-beta-key-password.txt
   MSYS_NO_PATHCONV=1 docker run --rm -e VEIL_BETA_PASSWORD eclipse-temurin:17-jre sh -c \
     'keytool -genkeypair -keystore /tmp/k.p12 -storetype PKCS12 -storepass:env VEIL_BETA_PASSWORD -alias veil-beta -keyalg RSA -keysize 4096 -validity 10000 -dname "CN=Veil private beta" >&2 && base64 -w0 /tmp/k.p12' > veil-beta-key.txt
   ```

   This leaves two files in your home folder: `veil-beta-key.txt` is the key
   and `veil-beta-key-password.txt` its password. Back on GitHub, in
   **Settings > Secrets and variables > Actions**, open the **Secrets** tab
   and add three repository secrets:

   | Name | Value |
   | --- | --- |
   | `VEIL_BETA_KEYSTORE_BASE64` | all the text in `veil-beta-key.txt` |
   | `VEIL_BETA_KEYSTORE_PASSWORD` | the text in `veil-beta-key-password.txt` |
   | `VEIL_BETA_KEY_ALIAS` | `veil-beta` |

   To see a file's text, run `notepad veil-beta-key.txt` on Windows or
   `open -e veil-beta-key.txt` on a Mac. Keep both files somewhere private
   and safe, outside the repository folder, and never send them to anyone:
   if the secrets are ever lost, only these files let a later build install
   over the app.
3. Build: go to **Actions > private-beta-ci > Run workflow**, pick the branch
   `main` and press **Run workflow**. A run that started before you added the
   variables builds for localhost: start a new one with **Run workflow**.
4. Open the run and wait for the **android-build** job (10 to 20 minutes). The
   other jobs do not matter for the app.
5. At the bottom of the run page, under **Artifacts**, the name must be
   `veil-android-profile-veil.example.com`. If it ends in `-throwaway-key`,
   the build did not find the beta key: check the three secrets and start a
   new run. A pull request run always ends in `-throwaway-key`, whatever the
   secrets: build with **Run workflow** instead. If it says `veil-android-debug-points-at-localhost`, the build did
   not see the variables: check them and start a new run.

## 4. Install the app (phone)

1. Download the artifact (you must be signed in to GitHub; it is kept for 7
   days). It is a zip. Unzip it to get `app-profile.apk`.
2. Get the APK onto your phone, over a USB cable or by sending it to
   yourself. Send it to your friends privately the same way. Do not post it
   anywhere public: it has your server address inside.
3. On the phone, tap the APK. Android asks to allow installs from that app
   (your browser or Files): tap **Settings**, turn on **Allow from this
   source**, go back and tap **Install**. If Google Play Protect warns about an
   unknown app, tap **More details > Install anyway**.

Later builds install over this one: see [Updating the app](#updating-the-app).
An APK from a `-throwaway-key` artifact can't be updated that way. A newer APK
fails with "App not installed", and the old app has to be uninstalled first,
which deletes that phone's account for good. The old account stays on the
server and keeps its handle, so signing up again needs a new handle.

## 5. Sign up and add a friend

1. Open Veil. On **Privacy notice**, tick the box and tap **Agree and
   continue**. On **Before you start**, tick **I understand a lost account
   can't be recovered** and tap **Continue**.
2. Choose a handle: 3 to 32 lowercase letters, numbers, dots or underscores.
   You can't change it later. Tap **Create account**.
3. Optional: **Settings > App lock** to set a PIN.
4. Your friend signs up too. Tell each other your handles in person or on a
   call. Then go to **Contacts > Add contact**, type the handle, tap **Add**,
   then **Message**. (Or **Chats > New chat** and type the handle.)
5. If your friend's chat appears before you save their name (the
   **Nickname** field in **Add contact**) or tap **Message** on their
   contact, it waits as a message request: open it and tap **Accept** (see
   [What to try](#what-to-try)). **Add** then **Message**, as in step 4,
   accepts it too.
6. In the chat, tap the **Safety number** icon at the top. Compare the numbers
   with your friend's phone, side by side or on a call, then tap **Mark as
   verified**.

## What to try

Veil now holds back chats from accounts you haven't talked to and warns
about common scam messages. The checks run on the phone and send nothing,
so the privacy policy needs no change. To see them, make a second account on
another phone that has never written to you and has not been added as a
contact on your phone:

- **Send a message from the new account.** On your phone it arrives as a
  request: Chats shows "Message request" instead of the text, and the chat
  shows **Block**, **Report** and **Accept** where the text field would be.
  Until you tap **Accept**, the other phone gets no read receipt, doesn't see
  you typing, and its photos and files wait until you tap them. (Its
  delivered tick still shows.)
- **Send "Hi mum, this is my new number"** from that account. Your phone
  shows the banner "Make sure it's really them" over the chat and a warning
  line under the message.
- **Send a link** such as `https://example.com` from that account. Tapping
  it first opens a sheet with the site's domain and the full address;
  nothing opens until you tap **Open**.

## What works and what does not

- **Works:** sign-up, one-to-one and group chats, messages arriving live while
  the app is open, disappearing messages, app lock, safety numbers. The same
  server also has the web version at `https://veil.example.com/demo/`.
- **Photos and files** work through `veil-files.example.com` from step 1.
  Without that hostname they fail to send and to download.
- **No push notifications.** Nothing tells you about a message while the app
  is closed; it shows up when you open the app.
- **No calls and no voice messages** in the Android app.
- **Your PC is the server.** When it sleeps, shuts down or goes offline, Veil
  stops working. Messages written meanwhile wait on the phone and are sent
  when the server answers again. If the app is closed before then, they wait
  until it is opened.

## Updating the app

When a fix lands on `main`:

1. Build again: **Actions > private-beta-ci > Run workflow** on `main`.
2. Download the new artifact and send the APK to your testers as in step 4.
3. On the phone, tap the APK, then **Update** (or **Install**). The account,
   chats and contacts stay.

This works between APKs signed with the beta key. The first APK with the key
can't install over one from a `-throwaway-key` artifact: each tester who has
that one uninstalls it once, which deletes the account, installs the new APK
and signs up again with a new handle. Switch before the test starts if you
can. Don't change the three secrets during the test: an APK signed with
another key can't update the app.

Once the repository variable `VEIL_BETA_TLS_PINS` is set (see
[vps-beta.md](vps-beta.md#get-the-tls-pin)), each new APK pins the server's
TLS key and talks only to the server that shows it. A tunnel to your PC no
longer works with those APKs; delete the variable to go back to it.

Moving a tester from this APK to the Google Play version
([play-store-release.md](play-store-release.md)) also means a new account:
Google signs the Play version with its own key, so the phone can't update
the APK to it. The tester uninstalls the APK, which deletes the account and
its chats (there is no backup), installs Veil from Google Play and signs up
again.

## Stop, restart, reset

```bash
# Stop. Accounts and messages stay.
docker compose --env-file .env.beta -f docker-compose.demo.yml --profile tunnel down
# Start again, also after you change .env.beta.
docker compose --env-file .env.beta -f docker-compose.demo.yml --profile tunnel up -d
```

After a reboot the containers start again once Docker is running. Adding
`-v` to the stop command deletes every account and message on the server.
After that, each tester's app signs itself out the next time it reaches the
server, and the tester signs up again. The old handles are free again, since
the server no longer knows them.

When the test is over, delete the two GitHub variables and the three secrets
from step 3. While the variables are set, every build of this repository, pull
requests and `main` included, makes an APK for your server.

## No domain (quick tunnel)

Cloudflare can give you a random `trycloudflare.com` address without a domain
or a token. It works for a one-day test, with a catch: the address changes
every time the tunnel restarts (a closed terminal, a reboot). A new address
means new GitHub variables and a new APK. With the beta key from step 3,
testers install that APK over the old app as in
[Updating the app](#updating-the-app), and their accounts stay. An APK from a
`-throwaway-key` artifact can't be updated: each tester uninstalls it, which
deletes the account, and signs up again with a new handle (the old accounts
stay on your server, so their handles stay taken).

Skip step 1. Do this in place of step 2:

1. Run the three commands at the top of step 2 to make `.env.beta`. In it,
   fill in `VEIL_JWT_SECRET`, `VEIL_RETIRED_HANDLE_PEPPER` and
   `VEIL_MINIO_ROOT_PASSWORD` as step 2 says, and set
   `CLOUDFLARE_TUNNEL_TOKEN` to `unused`. Leave the two addresses as
   `replace` for now.
2. Start the server without the tunnel container, and find its network:

   ```bash
   docker compose --env-file .env.beta -f docker-compose.demo.yml up -d --build
   docker network ls
   ```

   The network is the one whose name ends in `_default`, for example
   `veil_default`. Until step 5 the API keeps restarting, which is expected.
3. Open two more terminals and run one of these in each, with your network's
   name in place of `veil_default`. Leave both running the whole time:

   ```bash
   docker run --rm --network veil_default cloudflare/cloudflared:2024.12.2 tunnel --url http://api:3000
   docker run --rm --network veil_default cloudflare/cloudflared:2024.12.2 tunnel --url http://minio:9000
   ```

   Each prints an address like `https://some-random-words.trycloudflare.com`.
   The first one is the app's server, the second one is for photos and files.
4. In `.env.beta`, set `VEIL_ALLOWED_ORIGINS` to the first address and
   `VEIL_S3_PUBLIC_ENDPOINT` to the second, with no slash at the end. Now
   `grep -n '=replace' .env.beta` must print nothing.
5. Back in your first terminal (not a tunnel terminal), start the server again
   so the API reads the new settings:

   ```bash
   docker compose --env-file .env.beta -f docker-compose.demo.yml up -d
   ```

   Check it with the two `curl` lines from step 2, using your two addresses.
6. Go on with [step 3](#3-build-the-app-github). The GitHub variables use the
   first address: `https://some-random-words.trycloudflare.com/v1` and
   `https://some-random-words.trycloudflare.com`.

Leave out `--profile tunnel` from the commands in
[Stop, restart, reset](#stop-restart-reset).

## If something is wrong

- **The app says "Couldn't start":** the APK has a bad server address. Check
  the artifact name and the two variables, then build again.
- **Chats say "Connecting…" or sign-up fails:** open
  `https://veil.example.com/v1/health` in the phone's browser. If that fails,
  run `docker compose --env-file .env.beta -f docker-compose.demo.yml logs cloudflared --tail=20`
  and check the hostname points at `http://api:3000`. WebSockets must be on
  for your domain in Cloudflare (**Network > WebSockets**, on by default).
- **Photos don't send:** run the last `curl` from step 2, check
  `VEIL_S3_PUBLIC_ENDPOINT` is exactly your files address, and run the start
  command again after any change.
- **The server doesn't start:** `grep -n '=replace' .env.beta` must print
  nothing. Then read
  `docker compose --env-file .env.beta -f docker-compose.demo.yml logs api --tail=50`.
- **The api keeps restarting and its log says `./docker-entrypoint.sh: not
  found` or `no such file or directory`:** your copy of the repository has
  Windows line endings from before this was fixed. Run `git pull`, then the
  start command from step 2 again (it has `--build`).
- **"App not installed" when updating:** the new APK was signed with another
  key than the app on the phone. Check that the artifact name has no
  `-throwaway-key` and that the three secrets are unchanged, then build again.
  Uninstalling deletes the account.

More about the tunnel itself: [cloudflare-tunnel-deploy.md](cloudflare-tunnel-deploy.md)
(in Korean).
