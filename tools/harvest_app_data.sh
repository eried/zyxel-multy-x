#!/usr/bin/env bash
# Pull every piece of local state the Zyxel Multy app writes, from a rooted
# Android emulator the current adb session is talking to. Safe: read-only.
#
# Usage: bash tools/harvest_app_data.sh <out-dir>
set -euo pipefail

OUT="${1:-research/harvested/$(date +%Y%m%d-%H%M%S)}"
PKG="com.zyxel.multyx"
SDK="${ANDROID_SDK:-/c/Users/erwin/AppData/Local/Android/Sdk}"
ADB="$SDK/platform-tools/adb.exe"

mkdir -p "$OUT"
cd "$OUT"
echo "[harvest] into $(pwd)"

# Sanity check: adb has root
ID=$("$ADB" shell id 2>&1 | tr -d '\r')
echo "[harvest] adb identity: $ID"
if ! echo "$ID" | grep -q "uid=0"; then
  echo "[harvest] WARNING: not root, pulls may fail"
fi

echo "[harvest] app meta"
"$ADB" shell dumpsys package "$PKG" > dumpsys-package.txt 2>&1 || true
"$ADB" shell pm path "$PKG" > apk-paths.txt 2>&1 || true
"$ADB" shell "ls -laR /data/data/$PKG" > tree.txt 2>&1 || true

echo "[harvest] /data/data/$PKG"
"$ADB" shell "tar -cf - -C /data/data $PKG 2>/dev/null" > app-data.tar 2>&1 || true
ls -la app-data.tar

echo "[harvest] external cache dir, if any"
"$ADB" shell "tar -cf - -C /sdcard/Android/data $PKG 2>/dev/null" > app-external.tar 2>&1 || true

echo "[harvest] accounts (for Zyxel SSO cookies etc.)"
"$ADB" shell "settings get secure android_id" > android_id.txt 2>&1 || true

echo "[harvest] device-side logcat tail"
"$ADB" logcat -d -s "gY":V "fY":V "qY":V "XJ":V "XK":V "NB":V "MB":V \
  "OPALRestfulInstallController":V "RestfulInsallController":V \
  OkHttpClient:V System.out:V > logcat-filtered.txt 2>&1 || true

echo "[harvest] zero-knowledge summary (what we found, no values yet)"
if [ -f app-data.tar ] && [ -s app-data.tar ]; then
  mkdir -p app-data
  tar -xf app-data.tar -C app-data 2>/dev/null || true
  find app-data -maxdepth 4 -type f -printf '%p\t%s\n' | sort > files.tsv
  head -40 files.tsv
fi

echo "[harvest] done -> $(pwd)"
