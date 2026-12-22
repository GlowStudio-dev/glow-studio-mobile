#!/bin/bash
set -x
adb install -r apk/app-debug.apk
mkdir -p shots
shot() {
  name=$1; shift
  adb shell am force-stop no.hildrehyn.glowstudio
  adb shell am start -n no.hildrehyn.glowstudio/.MainActivity "$@"
  sleep 6
  adb exec-out screencap -p > shots/$name.png
}
shot a-connect
shot a-home --ez demo true
shot a-room --ez demo true --es room r1
shot a-light --ez demo true --es room r1 --es light l1
shot a-scenes --ez demo true --es tab scenes
shot a-templates --ez demo true --es tab scenes --es sub templates
shot a-settings --ez demo true --es tab settings
ls -la shots
adb logcat -d -b crash > shots/crash.txt || true
adb logcat -d | grep -E 'AndroidRuntime|glowstudio' | tail -80 >> shots/crash.txt || true
