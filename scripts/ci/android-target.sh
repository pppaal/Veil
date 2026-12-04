#!/usr/bin/env bash
#
# Which server an Android build talks to, read from the repository variables
# VEIL_BETA_API_BASE_URL, VEIL_BETA_REALTIME_URL and VEIL_BETA_TLS_PINS. The
# workflow passes them in as API_BASE_URL, REALTIME_URL and TLS_PINS, through
# env, never pasted into a script. Writes mode, server and pins to
# $GITHUB_OUTPUT. Run from the repository root.
#
#   android-target.sh apk     The testers' APK (ci.yml, android-build). No
#                             server: a debug build against localhost. A
#                             server: a profile build. Pins are optional.
#   android-target.sh bundle  The Play bundle (play-bundle.yml, and ci.yml's
#                             android-release-check). A release build, so the
#                             server and at least one pin are both required:
#                             VeilConfig.validateRuntimeConfiguration stops a
#                             release build that has no pin.
#
# A pin is 'spki:' or 'leaf:' and the base64 SHA-256 of the server's leaf
# certificate key or certificate, the format VEIL_TLS_PINS takes
# (apps/mobile/lib/src/core/network/pinned_http_client.dart). Pins are
# separated by commas. docs/vps-beta.md#get-the-tls-pin says how to get one.
set -eo pipefail

kind="${1:-}"
case "$kind" in
  apk | bundle) ;;
  *)
    echo "::error::Usage: scripts/ci/android-target.sh apk|bundle"
    exit 2
    ;;
esac

API_BASE_URL="${API_BASE_URL:-}"
REALTIME_URL="${REALTIME_URL:-}"
TLS_PINS="${TLS_PINS:-}"

if [ -z "$API_BASE_URL" ] || [ -z "$REALTIME_URL" ]; then
  if [ "$kind" = bundle ]; then
    echo "::error::Set both VEIL_BETA_API_BASE_URL and VEIL_BETA_REALTIME_URL: a Play build needs the address of its server (docs/play-store-release.md)."
    exit 1
  fi
  if [ -z "$API_BASE_URL" ] && [ -z "$REALTIME_URL" ]; then
    echo "No beta server set: debug build against http://localhost:3000."
    if [ -n "$TLS_PINS" ]; then
      echo "VEIL_BETA_TLS_PINS is set, but a debug build for localhost does not use it."
    fi
    echo "mode=debug" >> "$GITHUB_OUTPUT"
    exit 0
  fi
  echo "::error::Set both VEIL_BETA_API_BASE_URL and VEIL_BETA_REALTIME_URL, or neither."
  exit 1
fi

# The app joins API paths straight onto the base URL, so a slash at
# the end breaks every call, and socket.io reads a path in the
# realtime URL as a namespace the relay does not serve. Both need
# TLS: the app refuses plain http for a host that is not local.
label='[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?'
host="${label}(\.${label})+"
api_pattern="^https://${host}(:[0-9]+)?/v1\$"
realtime_pattern="^(https|wss)://${host}(:[0-9]+)?\$"
if [[ ! "$API_BASE_URL" =~ $api_pattern ]]; then
  echo "::error::VEIL_BETA_API_BASE_URL must look like https://veil.example.com/v1 (https, ending in /v1, nothing after it)."
  exit 1
fi
if [[ ! "$REALTIME_URL" =~ $realtime_pattern ]]; then
  echo "::error::VEIL_BETA_REALTIME_URL must look like https://veil.example.com (https, nothing after the host name)."
  exit 1
fi
server="${API_BASE_URL#https://}"
server="${server%%/*}"
server="${server%%:*}"
case "$server" in
  127.0.0.1 | 10.0.2.2)
    echo "::error::VEIL_BETA_API_BASE_URL names a local address; a phone would talk to itself."
    exit 1
    ;;
esac

# Spaces, tabs and line breaks from copying the text are dropped first: a pin
# never contains one. An empty entry (a comma at the end) is skipped, as the
# app skips it.
pins=()
if [ -n "$TLS_PINS" ]; then
  IFS=',' read -r -a entries <<< "$(printf '%s' "$TLS_PINS" | tr -d ' \t\r\n')"
  for pin in "${entries[@]}"; do
    if [ -n "$pin" ]; then
      pins+=("$pin")
    fi
  done
fi

# A wrong pin would lock every phone out of the server, so a pin that can
# never match stops the build. The text of a bad entry is not printed: if a
# key or a password was pasted here by mistake, the log would show it.
count=${#pins[@]}
for i in "${!pins[@]}"; do
  pin="${pins[$i]}"
  which="VEIL_BETA_TLS_PINS: pin $((i + 1)) of ${count}"
  case "$pin" in
    spki:* | leaf:*) ;;
    *)
      echo "::error::${which} does not start with spki: or leaf:. Copy the pin again (docs/vps-beta.md#get-the-tls-pin)."
      exit 1
      ;;
  esac
  value="${pin#*:}"
  # 32 bytes in standard base64 are 43 characters and one '='. Decoding and
  # encoding again must give the same text, as the app checks
  # (CertificatePinVerifier): any other form can never match.
  if [[ ! "$value" =~ ^[A-Za-z0-9+/]{43}=$ ]] \
    || [ "$(printf '%s' "$value" | base64 -d 2> /dev/null | base64 -w0)" != "$value" ]; then
    echo "::error::${which} is not a SHA-256 in base64 (44 characters ending in =). Copy the pin again (docs/vps-beta.md#get-the-tls-pin)."
    exit 1
  fi
done

if [ "$count" -eq 0 ] && [ "$kind" = bundle ]; then
  echo "::error::Set VEIL_BETA_TLS_PINS to the server's pin (docs/vps-beta.md#get-the-tls-pin). A release build of the app refuses to start without one."
  exit 1
fi

# A quick tunnel's certificate belongs to Cloudflare and changes without
# notice; an app pinned to it would soon reach nothing.
if [ "$count" -gt 0 ] && [[ "$server" == *.trycloudflare.com ]]; then
  echo "::error::A TLS pin cannot work with a trycloudflare.com address: the certificate there is Cloudflare's and changes. Use the server from docs/vps-beta.md, or delete VEIL_BETA_TLS_PINS."
  exit 1
fi

joined=$(IFS=','; printf '%s' "${pins[*]}")
if [ "$kind" = bundle ]; then
  echo "Release bundle for $API_BASE_URL and $REALTIME_URL."
  echo "mode=release" >> "$GITHUB_OUTPUT"
else
  echo "Profile build for $API_BASE_URL and $REALTIME_URL."
  echo "mode=profile" >> "$GITHUB_OUTPUT"
fi
if [ "$count" -gt 0 ]; then
  # Pins are hashes of the server's public key; the app carries them in the
  # clear, so the log may show them.
  echo "TLS pins: ${joined}"
else
  echo "No TLS pin: the app trusts the certificate authorities the phone trusts."
fi
echo "server=${server}" >> "$GITHUB_OUTPUT"
echo "pins=${joined}" >> "$GITHUB_OUTPUT"
