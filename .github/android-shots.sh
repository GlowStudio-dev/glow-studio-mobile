#!/bin/bash
set -x
adb install -r apk/app-debug.apk
mkdir -p shots
adb wait-for-device
until [ "$(adb shell getprop sys.boot_completed | tr -d '\r')" = 1 ]; do sleep 2; done
adb shell settings put global hide_error_dialogs 1 || true
sleep 25   # la systemet bli ferdig med oppstarten
# oppvarming (første start kompilerer appen)
adb shell am start -n no.hildrehyn.glowstudio/.MainActivity --ez demo true; sleep 15
shot() {
  name=$1; shift
  adb shell am force-stop no.hildrehyn.glowstudio
  adb shell am start -n no.hildrehyn.glowstudio/.MainActivity "$@"
  sleep 8
  adb shell am broadcast -a android.intent.action.CLOSE_SYSTEM_DIALOGS >/dev/null 2>&1 || true
  sleep 1
  adb exec-out screencap -p > shots/$name.png
}
shot a-connect
shot a-home --ez demo true
shot a-room --ez demo true --es room r1
shot a-light --ez demo true --es room r1 --es light l1
shot a-scenes --ez demo true --es tab scenes
shot a-templates --ez demo true --es tab scenes --es sub templates
shot a-music --ez demo true --es room r1 --ez music true
shot a-plan --ez demo true --es tab plan
shot a-plan3d --ez demo true --es tab plan --ez plan3d true
shot a-walk --ez demo true --es tab plan --ez plan3d true --ez walk true
shot a-sync --ez demo true --es tab sync
shot a-automation --ez demo true --es tab automation
shot a-settings --ez demo true --es tab settings
ls -la shots
adb logcat -d -b crash > shots/crash.txt || true
adb logcat -d | grep -E 'AndroidRuntime|glowstudio' | tail -80 >> shots/crash.txt || true
