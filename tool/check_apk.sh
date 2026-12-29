#!/usr/bin/env bash
# The APK people download: for 64-bit phones only, small enough for mobile
# data, and able to hand an update to Android's installer.
set -euo pipefail
apk="$1"
other=$(unzip -Z1 "$apk" 'lib/*' | grep -v '^lib/arm64-v8a/' || true)
if [ -n "$other" ]; then
  echo "::error::Libraries for other kinds of phone are in the APK:"
  echo "$other"
  exit 1
fi
unzip -Z1 "$apk" | grep -qx 'lib/arm64-v8a/libapp.so'
size=$(stat -c %s "$apk")
if [ "$size" -gt 40000000 ]; then
  echo "::error::The APK is $((size / 1000000)) MB; it should be about 25."
  exit 1
fi
aapt="$(ls -d "$ANDROID_HOME"/build-tools/* | sort -V | tail -1)/aapt2"
# Kept first: grep closing the pipe early would stop aapt2 and fail here.
manifest=$("$aapt" dump xmltree "$apk" --file AndroidManifest.xml)
for need in REQUEST_INSTALL_PACKAGES ACCESS_NETWORK_STATE UPDATE_PACKAGES_WITHOUT_USER_ACTION client_tracker.UpdateFiles client_tracker.UpdateDone client_tracker.UpdateJob client_tracker.updates; do
  if ! grep -q "$need" <<<"$manifest"; then
    echo "::error::$need is missing from the manifest."
    exit 1
  fi
done
echo "Fine: $((size / 1000000)) MB, 64-bit only."
