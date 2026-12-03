#!/usr/bin/env bash
#
# Reads the built app itself and stops a build that is not what it should be.
# Run from the repository root.
#
#   android-check.sh apk     ci.yml, android-build. Prints the APK's version
#                            and signing certificate (public; the same in every
#                            run with the beta key). A beta-key APK must carry
#                            that key and must not be debuggable. Uses aapt2
#                            and apksigner from the runner's Android SDK.
#                            In: MODE, SIGNED, CERTIFICATE.
#   android-check.sh bundle  play-bundle.yml and ci.yml's release check. The
#                            bundle at apps/mobile/build/app/outputs/bundle/release/app-release.aab
#                            must be signed, every file in it, by one key, the
#                            one in CERTIFICATE; its version code must be
#                            GITHUB_RUN_NUMBER; it must not be debuggable; it
#                            must be io.veil.mobile, target an API level
#                            Google Play takes, and load on phones with 16 KB
#                            memory pages. Uses jarsigner and keytool (bundles
#                            are signed like a JAR, not with apksigner),
#                            bundletool (scripts/ci/bundletool.sh puts it on
#                            the PATH), unzip and readelf.
#                            In: CERTIFICATE, GITHUB_RUN_NUMBER and KEY_NAME,
#                            the key's name in the log ("beta key" unless
#                            ci.yml's release check says "throwaway key").
set -eo pipefail

kind="${1:-}"
CERTIFICATE="${CERTIFICATE:-}"
KEY_NAME="${KEY_NAME:-beta key}"

# The SHA-256 of the first signer's certificate, as lowercase hex.
first_signer() {
  sed -n "$1" | head -1 | tr -d ': ' | tr 'A-F' 'a-f'
}

check_apk() {
  MODE="${MODE:-}"
  SIGNED="${SIGNED:-}"
  local apk sdk tools badging certs signer
  apk="apps/mobile/build/app/outputs/flutter-apk/app-${MODE}.apk"
  sdk="${ANDROID_HOME:-$ANDROID_SDK_ROOT}"
  tools=$(ls -d "$sdk"/build-tools/*/ 2> /dev/null | sort -V | tail -1)
  if badging=$("${tools}aapt2" dump badging "$apk") \
    && certs=$("${tools}apksigner" verify --print-certs "$apk"); then
    echo "$badging" | grep -E '^package:' || true
    echo "$certs" | grep -E 'certificate (DN|SHA-256)' || true
  elif [ "$SIGNED" = true ]; then
    echo "::error::Could not read the APK with aapt2 and apksigner from $sdk/build-tools."
    exit 1
  else
    echo "::warning::Could not read the APK with aapt2 and apksigner."
    exit 0
  fi
  if [ "$SIGNED" = true ] && echo "$badging" | grep -q '^application-debuggable'; then
    echo "::error::The beta-key APK is debuggable; build.gradle.kts must turn that off for profile builds."
    exit 1
  fi
  # Gradle could still have signed with the debug key; then the APK
  # would not install over the testers' app.
  signer=$(echo "$certs" | first_signer 's/^Signer #1 certificate SHA-256 digest: *//p')
  if [ "$SIGNED" = true ] && [ "$signer" != "$CERTIFICATE" ]; then
    echo "::error::The APK is not signed with the beta key (APK ${signer:-unknown}, beta key ${CERTIFICATE}); check signingConfig for profile in build.gradle.kts."
    exit 1
  fi
}

# Google Play's minimum target API level for new apps and app updates since
# 31 August 2026 (developer.android.com/google/play/requirements/target-sdk).
# Raise it when Google does.
PLAY_MIN_TARGET_SDK=36
BUNDLE=apps/mobile/build/app/outputs/bundle/release/app-release.aab

check_bundle() {
  local verified printed signers signer manifest attribute package version target
  if [ ! -f "$BUNDLE" ]; then
    echo "::error::No bundle at $BUNDLE."
    exit 1
  fi
  if [ -z "$CERTIFICATE" ]; then
    echo "::error::No certificate to compare the bundle's signer with; android-signing.sh bundle gives it."
    exit 1
  fi
  # jarsigner exits 0 for an unsigned file too. "jar verified." means the
  # signed entries match their signatures; it is printed even when some
  # entries are not signed at all (a file added after signing), and only a
  # warning below it says so. Both lines are read in English whatever the
  # runner's locale. Not -strict: it also fails a self-signed key, and an
  # upload key is self-signed.
  verified=$(jarsigner -J-Duser.language=en -J-Duser.country=US -verify "$BUNDLE" 2> /dev/null || true)
  if ! grep -qx 'jar verified.' <<< "$verified"; then
    echo "::error::The bundle is not signed, or its signature does not match its contents."
    exit 1
  fi
  if grep -q 'unsigned entries' <<< "$verified"; then
    echo "::error::The bundle has files that are not signed: it was changed after it was signed."
    exit 1
  fi
  printed=$(keytool -printcert -jarfile "$BUNDLE" 2> /dev/null || true)
  signers=$(grep -c '^Signer #' <<< "$printed" || true)
  signer=$(first_signer 's/^[[:space:]]*SHA256: *//p' <<< "$printed")
  if [ "$signers" != 1 ] || [ "$signer" != "$CERTIFICATE" ]; then
    echo "::error::The bundle is not signed with the ${KEY_NAME} alone (bundle ${signer:-unknown}, ${signers:-0} signer(s); ${KEY_NAME} ${CERTIFICATE}). Google Play would refuse it as an upload."
    exit 1
  fi
  echo "Signed by the ${KEY_NAME}: ${signer}"

  if ! manifest=$(bundletool dump manifest --bundle "$BUNDLE" 2> /dev/null); then
    echo "::error::bundletool could not read the bundle's manifest."
    exit 1
  fi
  attribute() {
    grep -o "[[:space:]]$1=\"[^\"]*\"" <<< "$manifest" | head -1 | sed 's/^[^"]*"//; s/"$//'
  }
  package=$(attribute package)
  version=$(attribute 'android:versionCode')
  target=$(attribute 'android:targetSdkVersion')
  echo "Package ${package:-unknown}, version code ${version:-unknown}, target API level ${target:-unknown}."
  # The package name is the app's identity on Google Play and can never change.
  if [ "$package" != io.veil.mobile ]; then
    echo "::error::The bundle's package is ${package:-unknown}, not io.veil.mobile."
    exit 1
  fi
  if [ "$version" != "$GITHUB_RUN_NUMBER" ]; then
    echo "::error::The bundle's version code is ${version:-unknown}, not this run's number ${GITHUB_RUN_NUMBER}."
    exit 1
  fi
  if grep -q 'android:debuggable="true"' <<< "$manifest"; then
    echo "::error::The bundle is debuggable. Google Play refuses a debuggable bundle."
    exit 1
  fi
  if ! [[ "$target" =~ ^[0-9]+$ ]] || [ "$target" -lt "$PLAY_MIN_TARGET_SDK" ]; then
    echo "::error::The bundle targets API level ${target:-unknown}; Google Play takes ${PLAY_MIN_TARGET_SDK} or higher. Set targetSdk in apps/mobile/android/app/build.gradle.kts."
    exit 1
  fi
  check_page_size
  # For the Play listing's permission table (docs/launch/play-store-listing.md).
  echo "Permissions in the bundle's manifest:"
  grep -o '<uses-permission[^>]*android:name="[^"]*"' <<< "$manifest" \
    | sed 's/.*android:name=//' | sort -u || true
}

# 16 KB memory pages. Google Play takes no app update after 31 January 2027
# whose native code cannot run on phones with 16 KB pages
# (developer.android.com/guide/practices/page-sizes). Two things must hold:
# the bundle asks Google Play to align its uncompressed native libraries to
# 16 KB inside the APKs it makes (Android Gradle Plugin 8.5.1 and later write
# PAGE_ALIGNMENT_16K), and every 64-bit library's LOAD segments are aligned
# to 16 KB or more (NDK r28 and later; libflutter.so, libapp.so and the
# sqlite3 package's prebuilt libsqlite3mc.so are). 32-bit libraries
# (armeabi-v7a) are not loaded on such phones and are not checked.
check_page_size() {
  local config libs lib aligns align count=0
  local unaligned=()
  if ! config=$(bundletool dump config --bundle "$BUNDLE" 2> /dev/null); then
    echo "::error::bundletool could not read the bundle's config."
    exit 1
  fi
  if ! grep -Eq '"alignment": *"PAGE_ALIGNMENT_(16|64)K"' <<< "$config"; then
    echo "::error::The bundle does not ask for 16 KB alignment of its native libraries (bundletool dump config shows no PAGE_ALIGNMENT_16K). Google Play takes no update without it from 1 February 2027. Android Gradle Plugin 8.5.1 or later writes it; check apps/mobile/android/settings.gradle.kts and that jniLibs.useLegacyPackaging is not set."
    exit 1
  fi
  if ! command -v readelf > /dev/null; then
    echo "::error::readelf (binutils) is not installed; it reads the native libraries' alignment."
    exit 1
  fi
  libs=$(mktemp -d)
  # unzip exits 11 when a pattern matches nothing; a bundle can lack one ABI.
  unzip -q -o "$BUNDLE" 'base/lib/arm64-v8a/*.so' 'base/lib/x86_64/*.so' -d "$libs" 2> /dev/null || true
  while IFS= read -r -d '' lib; do
    count=$((count + 1))
    # The last column of a LOAD line is its alignment, in hex.
    aligns=$(readelf -lW "$lib" 2> /dev/null | awk '$1 == "LOAD" { print $NF }')
    if [ -z "$aligns" ]; then
      unaligned+=("${lib#"$libs"/base/lib/} (not readable)")
      continue
    fi
    for align in $aligns; do
      if ! [[ "$align" =~ ^0x[0-9a-fA-F]+$ ]] || ((align < 0x4000)); then
        unaligned+=("${lib#"$libs"/base/lib/}")
        break
      fi
    done
  done < <(find "$libs" -type f -name '*.so' -print0 | sort -z)
  rm -rf "$libs"
  if [ "${#unaligned[@]}" -gt 0 ]; then
    echo "::error::Not aligned to 16 KB pages: ${unaligned[*]}. Google Play takes no update with them from 1 February 2027. Rebuild with NDK r28 or later, or update the plugin that ships the library."
    exit 1
  fi
  echo "16 KB pages: the bundle asks for 16 KB alignment, and its ${count} 64-bit native libraries are aligned to 16 KB or more."
}

case "$kind" in
  apk) check_apk ;;
  bundle) check_bundle ;;
  *)
    echo "::error::Usage: scripts/ci/android-check.sh apk|bundle"
    exit 2
    ;;
esac
