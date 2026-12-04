#!/usr/bin/env bash
#
# Puts Google's bundletool on the PATH of the steps after this one, for
# android-check.sh bundle. The runner's Android SDK does not ship it. The jar
# comes from the project's GitHub releases
# (https://github.com/google/bundletool/releases, the download
# developer.android.com/tools/bundletool points to) and must match the pinned
# SHA-256: a different file stops the build. To move to a newer release,
# change the version and the hash together.
set -eo pipefail

VERSION=1.18.3
SHA256=a099cfa1543f55593bc2ed16a70a7c67fe54b1747bb7301f37fdfd6d91028e29
URL="${BUNDLETOOL_URL:-https://github.com/google/bundletool/releases/download/${VERSION}/bundletool-all-${VERSION}.jar}"

dir="$RUNNER_TEMP/bundletool"
mkdir -p "$dir"
jar="$dir/bundletool-all-${VERSION}.jar"
if ! curl -fsSL --retry 3 -o "$jar" "$URL"; then
  echo "::error::Could not download bundletool ${VERSION}."
  exit 1
fi
if ! echo "${SHA256}  ${jar}" | sha256sum --check --status; then
  rm -f "$jar"
  echo "::error::The bundletool download does not match the SHA-256 pinned in scripts/ci/bundletool.sh."
  exit 1
fi
printf '#!/bin/sh\nexec java -jar "%s" "$@"\n' "$jar" > "$dir/bundletool"
chmod +x "$dir/bundletool"
echo "$dir" >> "$GITHUB_PATH"
echo "bundletool ${VERSION} (SHA-256 ${SHA256})."
