# Put Veil on Google Play

This guide takes Veil from this repository to the Google Play Store. You make
a Google Play developer account, run the server on a rented server with a
fixed address, let GitHub build and sign the app, test it with at least 12
people for 14 days, and then ask Google for a public release. You do not need
Flutter or Android Studio. Plan for three to four weeks, most of it waiting
for Google.

## Read this first

- **The server runs in development (test) mode.** A production server
  refuses to start until an outside firm has audited the encryption and the
  audit is attested. That has not happened, so this setup uses the mode meant
  for testing. That mode leaves out some production protections, for example
  the HSTS header and the check that refuses test-only message formats. Tell
  your testers.
- **The encryption has not been audited** by an outside firm yet. The store
  listing must not say it has been. Paste the listing text from `store/play`
  as step 6 says: CI checks those files, and a claim added in Play Console is
  not checked by anyone.
- **Moving a tester from the beta APK to Google Play deletes that tester's
  account.** The APK from [android-beta-today.md](android-beta-today.md) and
  the app from Google Play are signed by different keys (Google Play signs
  with its own key, see step 5), so Android will not install one over the
  other. The tester must uninstall the beta APK first, and uninstalling
  deletes the account on that phone for good: there is no account recovery.
  The old account stays on the server and keeps its handle, so the tester
  signs up again with a new handle. Move your testers to Google Play early,
  before they have chats they care about.
- **Keep the beta key files private.** `veil-beta-key.txt` and
  `veil-beta-key-password.txt` from the beta guide become your upload key:
  Google Play takes an update only when it is signed with that key. Keep both
  files somewhere private, outside the repository folder, and never send them
  to anyone. If they are lost, the account owner can ask Google to reset the
  upload key in Play Console, which takes days.
- **There is no account recovery.** A tester who loses the phone, resets it,
  or uninstalls the app loses that account.

## What you need

- The beta key in GitHub: the three secrets `VEIL_BETA_KEYSTORE_BASE64`,
  `VEIL_BETA_KEYSTORE_PASSWORD` and `VEIL_BETA_KEY_ALIAS` from step 3 of
  [android-beta-today.md](android-beta-today.md#3-build-the-app-github). If
  you have not made the key yet, make it now as that step says. No new
  secret is needed.
- A rented server with its own domain name, set up as
  [vps-beta.md](vps-beta.md) says. Your PC and a Cloudflare tunnel will not
  work for the Google Play app: see step 2.
- A Google account for Play Console, a payment card for the US$25 fee, and a
  photo ID.
- At least 12 testers with Android phones and Google accounts, if you sign
  up as a person (step 1).
- The privacy policy page online, as
  [privacy-policy-hosting.md](privacy-policy-hosting.md) says.

Below, `veil.example.com` stands for your server's address.

## 1. Make a developer account (Google Play)

1. Open play.google.com/console/signup and sign in with the Google account
   you want to own the app. Use an account you will keep: the app belongs to
   it.
2. Choose the account type:
   - **Yourself (personal account):** the account is in your own name. For a
     personal account made after 13 November 2023, Google lets you publish
     to everyone only after a closed test with at least 12 testers who stay
     opted in for at least 14 days in a row
     ([Google's page on this rule](https://support.google.com/googleplay/android-developer/answer/14151465)).
     Steps 7 and 8 cover it.
   - **An organization:** for a registered company. It needs a D-U-N-S
     number for the company, which can take weeks to get, and the 12-tester
     rule does not apply.
3. Pay the one-time US$25 fee.
4. Verify your identity: Play Console asks for a photo ID and checks your
   name against it. This can take a few days. Play Console also
   asks you to verify a phone number and the contact email address.
5. The contact email address you give is shown on the store listing. Use an
   address you read, and not one you want kept private.

You can go on with steps 2 to 4 while Google checks your identity.

## 2. Set up the server and its pin

1. Set up the server as [vps-beta.md](vps-beta.md) says. It runs all the
   time, has a domain name, and keeps the same TLS key.
2. Get the server's pin as
   [vps-beta.md](vps-beta.md#get-the-tls-pin) says. The pin is `spki:`
   followed by the 44 characters the pin command prints (the last one is
   `=`).
3. On GitHub, open the repository's **Settings > Secrets and variables >
   Actions**, then the **Variables** tab, and set three repository
   variables:

   | Name | Value |
   | --- | --- |
   | `VEIL_BETA_API_BASE_URL` | `https://veil.example.com/v1` |
   | `VEIL_BETA_REALTIME_URL` | `https://veil.example.com` |
   | `VEIL_BETA_TLS_PINS` | `spki:` and the 44 characters, with no spaces |

   If the first two already point at your PC's tunnel from the beta guide,
   change them to the server. No slash at the end of either.

Why the pin. The Google Play app is a release build, and a release build of
Veil refuses to start without a pin. The pin is a fingerprint of your
server's own TLS key. The app talks to the server only when it shows that
key, so a server or a network in between that shows any other certificate
gets no request from the app, not even its sign-in token. Encrypted photos
and files go to the files address, which the phone checks the usual way,
against the certificate authorities it trusts.

Why not Cloudflare. Behind a Cloudflare tunnel, or a domain with
Cloudflare's proxy on (the orange cloud), the phone sees Cloudflare's
certificate, not your server's. Cloudflare changes that certificate when it
wants to, and every installed app would then stop connecting until a new
version reached every phone. A `trycloudflare.com` address also changes at
every restart. The builds stop with an error if `VEIL_BETA_TLS_PINS` is set
together with a `trycloudflare.com` address. They cannot see a Cloudflare
proxy on your own domain, so if your domain's DNS is at Cloudflare, keep the
proxy off for the server's name (**DNS only**, the grey cloud).

The pin is also built into the testers' APK from now on: every
`private-beta-ci` build with `VEIL_BETA_TLS_PINS` set checks the server's
key the same way. Delete the variable to go back to the PC and tunnel setup.

**Never change the server's TLS key without planning it.** A new key means a
new pin, and every installed app with the old pin stops connecting. To move
to a new key: add its pin after the old one, separated by a comma
(`spki:old…=,spki:new…=`), build and release an update, wait until the
phones have installed it, and only then change the key on the server.
A spare key made ahead of time and kept off the server
([vps-beta.md](vps-beta.md#a-spare-key-optional)) does this in advance:
its pin sits next to the server's in `VEIL_BETA_TLS_PINS` from the first
release, so a lost server key can be replaced without waiting for a new build.

## 3. Create the app (Play Console)

1. In Play Console, choose **Create app**.
2. Fill in:
   - **App name:** the text in `store/play/title-en.txt`.
   - **Default language:** English (United States) – en-US.
   - **App or game:** App.
   - **Free or paid:** Free. A free app can never become paid.
3. Tick the declarations (Developer Program Policies, US export laws) and
   choose **Create app**.

The app's package name, `io.veil.mobile`, comes from the first bundle you
upload in step 5. It can never change afterwards.

## 4. Build the bundle (GitHub)

1. On GitHub, go to **Actions > play-bundle > Run workflow**, pick the branch
   `main` and press **Run workflow**.
2. Wait for the run to finish (15 to 25 minutes). A green tick means the
   bundle was built, signed with the beta key and checked: every file signed
   by that key alone, not debuggable, the version code is this run's number,
   an API level Google Play takes, and native code that runs on phones with
   16 KB memory pages.
3. At the bottom of the run page, under **Artifacts**, download
   `veil-play-bundle-veil.example.com` (you must be signed in to GitHub; it
   is kept for 14 days). It is a zip. Unzip it to get `app-release.aab`. That
   file is what you upload to Google Play.

If the run fails, open it and read the first red step. Its error says what to
fix:

| Error starts with | What to do |
| --- | --- |
| `Set both VEIL_BETA_API_BASE_URL and VEIL_BETA_REALTIME_URL` | Set the two variables from step 2. |
| `Set VEIL_BETA_TLS_PINS` | Set the pin from step 2. |
| `VEIL_BETA_TLS_PINS: pin …` | Set it again: `spki:` followed by the 44 characters the pin command prints. |
| `A TLS pin cannot work with a trycloudflare.com address` | Point the two address variables at your server. |
| `The Play bundle is signed with the beta key` | Add the three secrets from the beta guide. |
| `The beta keystore did not open` | Paste the password again, and check the alias is `veil-beta`. |
| `Not aligned to 16 KB pages` or `The bundle does not ask for 16 KB alignment` | A part of the app does not run on newer phones, and from 1 February 2027 Google Play refuses an update with it ([Google's page on 16 KB pages](https://developer.android.com/guide/practices/page-sizes)). A developer has to update that part; the error names the file. |

Each new run gets a new number, and that number is the version code Google
Play sees. Google Play refuses a version code it has had before, so for every
new upload press **Run workflow** again: re-running an old run keeps its old
number.

## 5. First upload and internal testing (Play Console)

1. In Play Console, open your app and go to **Test and release > Testing >
   Internal testing** (older menus: **Testing > Internal testing**). Choose
   **Create new release**.
2. Play Console asks how the app is signed (**App integrity** or **Play App
   Signing**). Let Google create and keep the app signing key: this is the
   choice Google recommends and the default for a new app
   ([Google's page on Play App Signing](https://support.google.com/googleplay/android-developer/answer/9842756)).
   Google signs the app that phones download with that key. The bundle you
   upload is signed with your beta key, and Google records that key as your
   upload key: every later bundle must be signed with it, which the
   `play-bundle` workflow does.
3. Upload `app-release.aab`. Under release notes, write one short line, for
   example `First test build.`
4. Choose **Next**, then **Save and publish** (or **Start rollout to Internal
   testing**). Warnings about debug symbols or a deobfuscation file do not
   stop the release.
5. Open the **Testers** tab, create an email list with your own Google
   account, and save. Copy the **Join on the web** link.
6. On your phone, open the link with that Google account, accept, and install
   Veil from Google Play. If the beta APK is on that phone, uninstall it
   first, and read the warning at the top: its account is deleted.
7. Open Veil and sign up. If sign-up fails or chats stay on "Connecting…",
   check the server as [vps-beta.md](vps-beta.md) says, and check that
   `VEIL_BETA_TLS_PINS` holds this server's pin.

Internal testing is for you and a few people and needs no review by Google.
It does not count toward the 12-tester rule: only a closed test does.

## 6. Store listing and app content (Play Console)

Google checks these pages before the first closed test release goes out.
The dashboard lists each one under **Set up your app**.

**Store listing** (**Grow users > Store presence > Main store listing**, or
**Store listing**):

| Field | What to put |
| --- | --- |
| App name | `store/play/title-en.txt` |
| Short description | `store/play/short-en.txt` |
| Full description | `store/play/full-en.txt` |
| App icon | `store/play/icon-512.png` |
| Feature graphic | `store/play/feature-graphic.png` |
| Phone screenshots | the six files in `store/play/screenshots`, in file-name order |

Copy the text exactly, with one exception: the full description ends with a
`Contact:` line. If that address is not one you read, put the contact email
from step 1 there. Do not add words such as "audited", "unbreakable" or
"military-grade": none of them is true.

**Store settings:** category **Communication**, and the contact email from
step 1.

**App content** (**Monitor and improve > Policy and programs > App
content**):

- **Privacy policy:** `https://pppaal.github.io/Veil/#en` (the address from
  [privacy-policy-hosting.md](privacy-policy-hosting.md); `#en` opens the
  English text). Open it once in a browser to check that it loads.
- **Ads:** No, the app has no ads.
- **Advertising ID:** No. Veil has no ads and does not read the advertising
  ID. Google asks this of every app that targets Android 13 or later
  ([Google's page on the advertising ID](https://support.google.com/googleplay/android-developer/answer/6048248)).
- **App access:** Veil has no login. Anyone can sign up in the app with a
  new handle, and needs no password, phone number or email. If Play Console
  asks for instructions, paste:

  ```
  No login is needed. Open the app, accept the privacy notice, tick the box
  on "Before you start", and pick any free handle (for example reviewer_a).
  The app creates the account on the phone. To send messages, use two
  phones, each with its own handle, and start a chat from one to the
  other's handle.
  ```

- **Content rating:** fill in the questionnaire as the "Content rating"
  section of [play-store-listing.md](launch/play-store-listing.md) says:
  users can talk to each other and share photos, and messages are encrypted
  so you cannot read them.
- **Target audience and content:** choose **18 and over** (or **16–17** and
  **18 and over**). Never choose **13–15** or a younger group: the privacy
  policy (section 8) says Veil is not for anyone under 14, and the 13–15
  group includes 13-year-olds.
- **Data safety:** copy the answers from
  [store/play/data-safety-answers.md](../store/play/data-safety-answers.md)
  row by row. Do not answer from memory, and do not make any answer look
  better than that file. The form also asks for a web address where people
  can ask for their account to be deleted
  ([Google's page on account deletion](https://support.google.com/googleplay/android-developer/answer/13327111)):
  give the privacy policy address. Its section 5 says how to delete an
  account. Google wants that page to offer a way to ask without the app as
  well; the page gives the email address `privacy@veil.app` for that. If
  that address does not reach you, have it changed everywhere it appears in
  `site/index.html` (sections 5 and 9 and the footer) to an address you
  read, and check the page again, before you submit the form.
- **Government apps, financial features, health, news:** No.

## 7. Closed testing: 12 testers, 14 days (Play Console)

1. Go to **Test and release > Testing > Closed testing** and open the track
   Play Console made (often called **Alpha**), or create one.
2. **Countries / regions:** add the countries your testers are in.
3. **Testers:** create an email list with the Google accounts of at least 12
   testers. Add a few more than 12: the count is of testers who stay opted
   in, and some will drop out.
4. **Create new release**, choose **Add from library** and pick the bundle
   from step 5, or upload a newer one from step 4. Save and send the release
   for review. Google reviews a closed test release before testers can
   install it, which can take a few days.
5. When it is approved, copy the **Join on the web** link from the
   **Testers** tab and send it privately to each tester. Each tester opens it
   with the Google account you added, chooses **Become a tester**, and
   installs Veil from Google Play.
6. Tell every tester, before they install:
   - Uninstall the beta APK first if they have it. Its account is deleted
     for good; they sign up again with a new handle.
   - Stay opted in and keep the app installed for at least 14 days in a row.
     Use it: Google asks how the test went before it allows a public release.
   - The server runs in test mode and the encryption has not been audited.

New versions during the test are fine: build with step 4 and add the bundle
to the closed testing track. Testers get the update from Google Play and keep
their accounts.

## 8. Apply for production (Play Console)

1. When at least 12 testers have been opted in for 14 days in a row, the
   dashboard offers **Apply for production**. Answer the questions about your
   test, your app and how ready it is. Say plainly that the server runs in
   test mode and that the encryption has not been audited yet.
2. Google replies by email. This can take a week or more. If it says no,
   read the reason, keep the closed test running and apply again later.
3. Once approved, go to **Test and release > Production**, create a release
   with the latest bundle (**Add from library**), choose the countries, and
   send it for review.

Until the encryption has been audited and the server runs in production
mode, keep the app's listing and your messages to testers honest about both.

## Updating the app

1. Build: **Actions > play-bundle > Run workflow** on `main` (step 4).
2. In Play Console, open the track (internal, closed or production), create a
   new release, upload the new `app-release.aab`, and roll it out.
3. Phones get the update from Google Play. Accounts, chats and contacts stay.

## If something is wrong

- **Google Play says the bundle is signed with the wrong key:** the three
  secrets changed since the first upload. Put back the values from your
  `veil-beta-key.txt` and `veil-beta-key-password.txt` and build again.
- **Google Play says the version code has already been used:** you uploaded
  a bundle from a re-run. Press **Run workflow** for a new run.
- **"App not installed" or an install that fails on a tester's phone:** the
  beta APK is still on it. Uninstall it (the account on it is deleted), then
  install from Google Play.
- **The app says "Couldn't start":** the build has a bad address or pin.
  Check the three variables from step 2 and build again.
- **Every phone stopped connecting at once, and the server works in a
  browser:** the server's TLS key changed, so its pin no longer matches. Put
  the old key back if you can. Otherwise put the new pin in
  `VEIL_BETA_TLS_PINS`, build, and release an update; phones connect again
  once they install it.
