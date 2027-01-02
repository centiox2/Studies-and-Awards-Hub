#!/usr/bin/env bash
# The Android update check, on a running emulator: $1 the folder with
# old.apk and new.apk (tool/update_check_android.dart, one build apart).
set -euo pipefail
apks="$1"
app=com.clienttracker.client_tracker
job=1900000001
sh() { adb shell "$@" | tr -d '\r'; }
need() { echo "ok: $1"; }
fail() {
  echo "::error::FAILED: $1"
  sh "run-as $app cat files/report.txt" || true
  sh dumpsys jobscheduler "$app" > jobs.txt || true
  head -60 jobs.txt
  adb logcat -d | grep -iE "PackageInstaller|UpdateJob|client_tracker|BAL|ActivityTaskManager" | tail -80 || true
  exit 1
}
until_ok() { # seconds, what, command
  local end=$((SECONDS + $1)) what="$2"
  shift 2
  while ! "$@"; do
    [ $SECONDS -lt $end ] || fail "$what"
    sleep 1
  done
  need "$what"
}
# Everything the phone says is read before it's searched: a search that stops
# at its first find would break the pipe, and count as a failure.
has() { # what to look for, command
  local what="$1" out
  shift
  out=$(sh "$@") || true
  grep -qE "$what" <<<"$out"
}
version() {
  local out
  out=$(sh dumpsys package "$app") || true
  sed -nE 's/.*versionCode=([0-9]+).*/\1/p' <<<"$out" | sed -n 1p
}
is_version() { [ "$(version)" = "$1" ]; }
reported() { has "$1" "run-as $app cat files/report.txt 2>/dev/null"; }
in_front() { has "ResumedActivity.*$app" dumpsys activity activities; }
behind() { ! in_front; }
notified() { has 'S&A Hub is updated' dumpsys notification --noredact; }
opened_or_said() { in_front || notified; }
job_there() { has "JOB #u0a[0-9]+/$job" dumpsys jobscheduler; }
job_gone() { ! job_there; }

begin() { # how, may install apps
  adb uninstall "$app" >/dev/null 2>&1 || true
  adb install "$apks/old.apk" >/dev/null
  sh appops set "$app" REQUEST_INSTALL_PACKAGES "$2"
  sh pm grant "$app" android.permission.POST_NOTIFICATIONS 2>/dev/null || true
  adb push "$apks/new.apk" /data/local/tmp/new.apk >/dev/null
  sh "run-as $app mkdir -p files/updates"
  sh "run-as $app cp /data/local/tmp/new.apk files/updates/SAHub-9.9.9.apk"
  sh "echo $1 | run-as $app sh -c 'cat > files/check.txt'"
  sh "echo kept | run-as $app sh -c 'cat > files/data.txt'"
  old=$(version)
  sh am start -n "$app/.MainActivity" >/dev/null
}
data_kept() { [ "$(sh "run-as $app cat files/data.txt")" = kept ]; }

echo "== Android $(sh getprop ro.build.version.release)"

echo "-- Update now"
begin now allow
new=$((old + 1))
until_ok 180 'the new version is in, and nobody was asked' is_version "$new"
# (Long: GitHub's smaller machines take most of a minute to open it.)
until_ok 120 'it opened again, or a notification says so' opened_or_said
if in_front; then echo "   (opened by itself)"; else echo "   (by notification)"; fi
reported 'quiet: true' || fail 'it knew it need not ask'
if reported 'asked'; then fail 'the phone asked'; fi
if data_kept; then need 'its data stayed'; else fail 'its data stayed'; fi

echo "-- While it isn't used"
sh input keyevent HOME
begin away allow
until_ok 120 'the app is waiting' reported waiting
until_ok 5 'nothing is planned while it can be seen' job_gone
sh input keyevent HOME
until_ok 30 'left to the phone once out of sight' job_there
is_version "$old" || fail 'nothing is installed at once'
sh am start -n "$app/.MainActivity" >/dev/null
until_ok 30 'opened again: not under someone’s hands' job_gone
sh input keyevent HOME
until_ok 30 'planned again' job_there
# Its half an hour, now.
sh cmd jobscheduler run -f "$app" "$job"
until_ok 120 'the new version is in' is_version "$new"
sleep 6
if behind; then need 'and stays out of the way'; else fail 'and stays out of the way'; fi
if notified; then fail 'without a word'; fi
if data_kept; then need 'its data stayed'; else fail 'its data stayed'; fi
sh am start -n "$app/.MainActivity" >/dev/null
until_ok 60 'the new version opens' reported 'opened with nothing to do'

echo "-- Downloading while another app is used"
sh input keyevent HOME
begin fetch allow
until_ok 60 'the download starts' reported 'fetching'
sh input keyevent HOME
sleep 1
# Stopped, as phones do with an app nobody looks at.
pid=$(sh pidof "$app")
sh "run-as $app kill -STOP $pid" || fail 'the app is stopped'
fetched() { has 'updates/[0-9a-f]+\.apk' "ls -d /sdcard/Android/data/$app/files/updates/*.apk"; }
until_ok 120 'the phone downloads it by itself' fetched
sleep 20
if reported 'fetched and checked'; then fail 'the app was stopped meanwhile'; fi
sh "run-as $app kill -CONT $pid"
sh am start -n "$app/.MainActivity" >/dev/null
until_ok 90 'it is there and right when the app is opened' reported 'fetched and checked'

echo "-- Not allowed to install apps"
sh input keyevent HOME
begin now ignore
until_ok 120 'it knows the person is asked' reported 'quiet: false'
until_ok 60 'the phone’s own installer opens' reported 'asked'
is_version "$old" || fail 'nothing goes in without a yes'
echo "All fine."
