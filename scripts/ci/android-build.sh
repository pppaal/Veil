#!/usr/bin/env bash
#
# Builds the Android app with the server and pins android-target.sh chose.
# Run from the repository root.
#
#   android-build.sh apk     ci.yml, android-build: a debug APK for localhost,
#                            or a profile APK for the beta server.
#   android-build.sh bundle  play-bundle.yml and ci.yml's release check: the
#                            signed release bundle (.aab) for Google Play, at
#                            apps/mobile/build/app/outputs/bundle/release/app-release.aab.
#
# In: MODE (debug, profile or release) and pins from android-target.sh,
# SIGNED from android-signing.sh, API_BASE_URL and REALTIME_URL (the
# repository variables), TLS_PINS (android-target.sh's pins, spaces already
# dropped) and GITHUB_RUN_NUMBER.
set -eo pipefail

kind="${1:-}"
MODE="${MODE:-}"
SIGNED="${SIGNED:-}"
API_BASE_URL="${API_BASE_URL:-}"
REALTIME_URL="${REALTIME_URL:-}"
TLS_PINS="${TLS_PINS:-}"

server=(
  --dart-define=VEIL_API_BASE_URL="$API_BASE_URL"
  --dart-define=VEIL_REALTIME_URL="$REALTIME_URL"
)
if [ -n "$TLS_PINS" ]; then
  server+=(--dart-define=VEIL_TLS_PINS="$TLS_PINS")
fi

case "$kind" in
  apk)
    cd apps/mobile
    if [ "$MODE" = profile ] && [ "$SIGNED" = true ]; then
      # The run number only grows, so each APK is an update to the last.
      flutter build apk --profile --build-number="$GITHUB_RUN_NUMBER" "${server[@]}"
    elif [ "$MODE" = profile ]; then
      flutter build apk --profile "${server[@]}"
    else
      flutter build apk --debug
    fi
    ;;
  bundle)
    # The steps before this one stop a build without these; this is the
    # last line before a bundle Google Play would accept.
    if [ "$MODE" != release ] || [ "$SIGNED" != true ] || [ -z "$TLS_PINS" ]; then
      echo "::error::A Play bundle needs the server and pin from android-target.sh bundle and the key from android-signing.sh bundle."
      exit 1
    fi
    cd apps/mobile
    # Google Play refuses a version code it has seen before, and the run
    # number only grows. Re-running an old run keeps its number.
    flutter build appbundle --release --build-number="$GITHUB_RUN_NUMBER" "${server[@]}"
    ;;
  *)
    echo "::error::Usage: scripts/ci/android-build.sh apk|bundle"
    exit 2
    ;;
esac
