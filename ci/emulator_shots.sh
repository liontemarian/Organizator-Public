#!/usr/bin/env bash
# Rulează pe emulator: instalează, pornește, trece prin ecrane, face capturi.
set -x
PKG=com.liontemarian.organizator
mkdir -p shots
shot() { sleep "${2:-3}"; adb exec-out screencap -p > "shots/$1.png"; }

adb install -r organizator-*.apk
adb shell pm grant $PKG android.permission.POST_NOTIFICATIONS || true
adb logcat -c || true
adb shell am start -n $PKG/.MainActivity
shot 01-onboarding 25

adb shell input swipe 500 1800 500 300 300
sleep 1
adb shell input swipe 500 1800 500 300 300
sleep 2
shot 01b-onboarding-jos 1
python3 ci/tap.py "i have read" "am citit"
sleep 1
python3 ci/tap.py "get started" "începe"
shot 02-calendar 6
python3 ci/tap.py "allow" "permite"
shot 03-calendar 3

python3 ci/tap.py "import timetable" "import orar"
shot 04-import 4
adb shell input keyevent 4
python3 ci/tap.py "shifts" "ture"
shot 05-ture 4
adb shell input keyevent 4

python3 ci/tap.py "notes" "notițe"
shot 06-notite
python3 ci/tap.py "assistant" "asistent"
shot 07-asistent
python3 ci/tap.py "profile" "profil"
shot 08-profil 4
python3 ci/tap.py "settings" "setări"
shot 09-setari
adb shell input swipe 500 1800 500 400 400
shot 10-setari-ai 2
adb shell input swipe 500 1800 500 400 400
adb shell input swipe 500 1800 500 400 400
shot 11-setari-jos 2

adb logcat -d > shots/logcat.txt || true
exit 0
