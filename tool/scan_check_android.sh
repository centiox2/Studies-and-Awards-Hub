#!/usr/bin/env bash
# The Android scan check, on a running emulator: $1 the APK made from
# tool/scan_check_android.dart, $2 the folder for the pictures.
set -euo pipefail
apk="$1" out="$2"
app=com.clienttracker.client_tracker
mkdir -p "$out"
said() { adb logcat -d | tr -d '\r' | grep -o 'SCANCHECK.*' || true; }
front() { adb shell dumpsys activity activities | tr -d '\r' | grep -m1 ResumedActivity || true; }
bad=0
check() { # what, whether it's fine
  if [ "$2" = yes ]; then echo "ok: $1"; else echo "::error::FAILED: $1"; bad=1; fi
}

adb logcat -c
adb install "$apk" >/dev/null
adb shell am start -n "$app/.MainActivity" >/dev/null
end=$((SECONDS + 240))
scanner=no
while [ $SECONDS -lt $end ]; do
  if grep -q 'com.google.android.gms' <<<"$(front)"; then scanner=yes; break; fi
  if grep -q 'scan: gave up' <<<"$(said)"; then break; fi
  sleep 2
done
lines=$(said)
echo "$lines"
front
adb shell dumpsys package com.google.android.gms | grep -m1 versionName || true
# The first time, the phone fetches the scanner while its page is open.
for i in 1 2 3 4; do
  adb exec-out screencap -p > "$out/scan$i.png" || true
  sleep 12
done
adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 && adb pull /sdcard/ui.xml "$out/ui.xml" >/dev/null || true
adb logcat -d > "$out/log.txt"
grep -iE "ComponentDiscovery|Could not instantiate|mlkit" "$out/log.txt" | head -20 || true

grep -q 'text:.*EASTVALE' <<<"$lines" && r=yes || r=no
check "text in a photo is read" "$r"
grep -qE 'push: (token|token_failed)' <<<"$lines" && r=yes || r=no
check "notifications start" "$r"
check "Scan opens Google's scanner" "$scanner"
exit $bad
