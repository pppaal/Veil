#!/usr/bin/env bash
#
# Writes apps/mobile/android/keystore.properties from the owner's beta key, so
# Gradle signs with it (app/build.gradle.kts), and names the artifact. Run
# from the repository root.
#
#   android-signing.sh apk     The testers' APK (ci.yml, android-build).
#                              Without the key, or in a pull request, the
#                              profile build keeps the runner's throwaway
#                              debug key and its artifact name says so.
#   android-signing.sh bundle  The Play bundle (play-bundle.yml). The beta key
#                              is the upload key Google Play knows the app by,
#                              so without it the build stops.
#
# In: MODE and SERVER (from android-target.sh), EVENT (github.event_name) and
# the secrets VEIL_BETA_KEYSTORE_BASE64, VEIL_BETA_KEYSTORE_PASSWORD,
# VEIL_BETA_KEY_ALIAS and VEIL_BETA_KEY_PASSWORD as KEYSTORE_BASE64,
# KEYSTORE_PASSWORD, KEY_ALIAS and KEY_PASSWORD. KEY_NAME is the key's name
# in the log: "beta key" unless ci.yml's release check, which signs with a
# key made on its runner, says "throwaway key". Out ($GITHUB_OUTPUT):
# artifact, signed (true or false) and, when signed, certificate.
#
# The secrets reach this script through env only. It never echoes them and
# runs no command that prints them; GitHub also masks them in the log. The
# keystore goes to the runner's temp directory, outside the checkout, and
# keystore.properties is gitignored; neither is uploaded.
set -eo pipefail

kind="${1:-}"
case "$kind" in
  apk | bundle) ;;
  *)
    echo "::error::Usage: scripts/ci/android-signing.sh apk|bundle"
    exit 2
    ;;
esac

MODE="${MODE:-}"
SERVER="${SERVER:-}"
EVENT="${EVENT:-}"
KEYSTORE_BASE64="${KEYSTORE_BASE64:-}"
KEYSTORE_PASSWORD="${KEYSTORE_PASSWORD:-}"
KEY_ALIAS="${KEY_ALIAS:-}"
KEY_PASSWORD="${KEY_PASSWORD:-}"
KEY_NAME="${KEY_NAME:-beta key}"

if [ "$kind" = apk ]; then
  if [ "$MODE" != profile ]; then
    echo "artifact=veil-android-debug-points-at-localhost" >> "$GITHUB_OUTPUT"
    echo "signed=false" >> "$GITHUB_OUTPUT"
    exit 0
  fi
  throwaway() {
    echo "$1"
    echo "artifact=veil-android-profile-${SERVER}-throwaway-key" >> "$GITHUB_OUTPUT"
    echo "signed=false" >> "$GITHUB_OUTPUT"
    exit 0
  }
  if [ -z "$KEYSTORE_BASE64" ] && [ -z "$KEYSTORE_PASSWORD" ] && [ -z "$KEY_ALIAS" ] && [ -z "$KEY_PASSWORD" ]; then
    throwaway "No beta key in the secrets: signed with this runner's throwaway debug key."
  fi
  if [ -z "$KEYSTORE_BASE64" ] || [ -z "$KEYSTORE_PASSWORD" ] || [ -z "$KEY_ALIAS" ]; then
    echo "::error::Set VEIL_BETA_KEYSTORE_BASE64, VEIL_BETA_KEYSTORE_PASSWORD and VEIL_BETA_KEY_ALIAS together (docs/android-beta-today.md)."
    exit 1
  fi
  if [ "$EVENT" = pull_request ]; then
    throwaway "Pull request build: the beta key is kept for pushed branches and manual runs."
  fi
  artifact="veil-android-profile-${SERVER}"
else
  if [ "$MODE" != release ]; then
    echo "::error::The Play bundle is a release build; android-target.sh bundle chooses its server first."
    exit 1
  fi
  if [ -z "$KEYSTORE_BASE64" ] || [ -z "$KEYSTORE_PASSWORD" ] || [ -z "$KEY_ALIAS" ]; then
    echo "::error::The Play bundle is signed with the beta key, Google Play's upload key for Veil. Set VEIL_BETA_KEYSTORE_BASE64, VEIL_BETA_KEYSTORE_PASSWORD and VEIL_BETA_KEY_ALIAS (docs/android-beta-today.md, step 3)."
    exit 1
  fi
  artifact="veil-play-bundle-${SERVER}"
fi

umask 077
keystore="$RUNNER_TEMP/veil-beta-key/veil-beta.p12"
mkdir -p "$(dirname "$keystore")"
# Line breaks and spaces from copying the text are dropped first.
if ! printf '%s' "$KEYSTORE_BASE64" | tr -d ' \r\n\t' | base64 -d > "$keystore" 2> /dev/null; then
  echo "::error::VEIL_BETA_KEYSTORE_BASE64 is not base64 text. Copy all the text in veil-beta-key.txt again (docs/android-beta-today.md)."
  exit 1
fi
# A password or alias copied out of a file or an editor can carry
# the line break at its end; the key's own never has one.
KEYSTORE_PASSWORD=$(printf '%s' "$KEYSTORE_PASSWORD" | tr -d '\r\n')
KEY_PASSWORD=$(printf '%s' "$KEY_PASSWORD" | tr -d '\r\n')
KEY_ALIAS=$(printf '%s' "$KEY_ALIAS" | tr -d '\r\n')
# A key with no password of its own uses the keystore password.
if [ -z "$KEY_PASSWORD" ]; then
  KEY_PASSWORD="$KEYSTORE_PASSWORD"
fi
export KEYSTORE_PASSWORD KEY_PASSWORD
# Opens the keystore and signs a throwaway request with the key, so
# a wrong password or alias fails here with a plain message instead
# of deep in Gradle. Only the public certificate's fingerprint is
# printed; it stays the same in every run signed with this key.
if ! keytool -certreq -keystore "$keystore" -storepass:env KEYSTORE_PASSWORD \
  -alias "$KEY_ALIAS" -keypass:env KEY_PASSWORD -file /dev/null > /dev/null 2>&1; then
  echo "::error::The beta keystore did not open with VEIL_BETA_KEYSTORE_PASSWORD and VEIL_BETA_KEY_ALIAS (and VEIL_BETA_KEY_PASSWORD, if set). Paste the text in veil-beta-key-password.txt again, and check the alias is veil-beta (docs/android-beta-today.md)."
  exit 1
fi
# The SHA-256 of the key's public certificate, as apksigner and keytool
# print it; android-check.sh compares the built app's signer with it.
certificate=$(keytool -exportcert -keystore "$keystore" -storepass:env KEYSTORE_PASSWORD \
  -alias "$KEY_ALIAS" 2> /dev/null | sha256sum | cut -d' ' -f1)
echo "${KEY_NAME^} certificate SHA-256: ${certificate}"
echo "certificate=${certificate}" >> "$GITHUB_OUTPUT"
# Properties files treat a backslash as an escape.
escape() { printf '%s' "$1" | sed 's/\\/\\\\/g'; }
{
  printf 'storeFile=%s\n' "$(escape "$keystore")"
  printf 'storePassword=%s\n' "$(escape "$KEYSTORE_PASSWORD")"
  printf 'keyAlias=%s\n' "$(escape "$KEY_ALIAS")"
  printf 'keyPassword=%s\n' "$(escape "$KEY_PASSWORD")"
} > apps/mobile/android/keystore.properties
echo "Signed with the ${KEY_NAME}; version code ${GITHUB_RUN_NUMBER}."
echo "artifact=${artifact}" >> "$GITHUB_OUTPUT"
echo "signed=true" >> "$GITHUB_OUTPUT"
