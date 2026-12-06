#!/usr/bin/env bash
# Rulează pe emulator: instalează, pornește, trece prin ecrane, face capturi.
set -x
PKG=com.liontemarian.organizator
mkdir -p shots
shot() { sleep "${2:-3}"; adb exec-out screencap -p > "shots/$1.png"; }
SIZE=$(adb shell wm size | grep -oE '[0-9]+x[0-9]+' | tail -1)
W=${SIZE%x*}; H=${SIZE#*x}
up() { adb shell input swipe $((W/2)) $((H*8/10)) $((W/2)) $((H*2/10)) 300; sleep 1; }

adb install -r organizator-*.apk
adb shell pm grant $PKG android.permission.POST_NOTIFICATIONS || true
adb logcat -c || true
adb shell am start -n $PKG/.MainActivity
shot 01-onboarding 25

up; up; up
shot 01b-onboarding-jos 1
python3 ci/tap.py "i have read" "am citit"
sleep 1
python3 ci/tap.py "get started" "începe"
shot 02-calendar 6
python3 ci/tap.py "allow" "permite"
shot 03-calendar 3

python3 ci/tap.py "import timetable" "import orar"
shot 04-import 4
python3 ci/tap.py "back" "înapoi" || true
python3 ci/tap.py "shifts" "ture"
shot 05-ture 4
python3 ci/tap.py "back" "înapoi" || true

python3 ci/tap.py "notes" "notițe"
shot 06-notite
python3 ci/tap.py "assistant" "asistent"
shot 07-asistent
python3 ci/tap.py "profile" "profil"
shot 08-profil 4
python3 ci/tap.py "settings" "setări"
shot 09-setari
up; up
shot 10-setari-ai 2
up; up; up
shot 11-setari-jos 2

adb logcat -d > shots/logcat.txt || true
exit 0
