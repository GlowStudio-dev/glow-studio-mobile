#!/bin/bash
# Butikkbilder og korte skjermopptak (Google Play), norsk og engelsk, i demomodus.
set -x
adb install -r apk/app-debug.apk
mkdir -p media
adb wait-for-device
until [ "$(adb shell getprop sys.boot_completed | tr -d '\r')" = 1 ]; do sleep 2; done
adb shell settings put global hide_error_dialogs 1 || true
adb shell settings put system screen_off_timeout 600000 || true
sleep 25
adb shell am start -n no.hildrehyn.glowstudio/.MainActivity --ez demo true; sleep 15
for L in nb en; do
  clip() {
    name=$1; secs=$2; shift 2
    adb shell am force-stop no.hildrehyn.glowstudio
    adb shell am start -n no.hildrehyn.glowstudio/.MainActivity --ez demo true --es lang $L "$@"
    sleep 7
    adb shell am broadcast -a android.intent.action.CLOSE_SYSTEM_DIALOGS >/dev/null 2>&1 || true
    adb shell screenrecord --time-limit $secs --bit-rate 8000000 /sdcard/clip.mp4
    adb pull /sdcard/clip.mp4 "media/android_${L}_${name}.mp4"
    adb exec-out screencap -p > "media/android_${L}_${name}.png"
  }
  clip 1-home 4
  clip 2-room 4 --es room r1
  clip 3-light 4 --es room r1 --es light l1
  clip 4-music 5 --es tab sync
  clip 5-plan3d 5 --es tab plan --ez plan3d true
  clip 6-automation 3 --es tab automation
  clip 7-scenes 3 --es tab scenes
  clip 8-studio 3 --es tab scenes --es sub studio
done
ls -la media
