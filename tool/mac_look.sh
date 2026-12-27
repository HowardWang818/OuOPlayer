#!/bin/bash
# Run by .github/workflows/mac.yml: opens the built app on the build machine
# with a few songs in ~/Music and takes pictures of it.
set -u
cd "$(dirname "$0")/.."
app=build/macos/Build/Products/Release/OuOPlayer.app
mkdir -p look ~/Music/測試專輯
cp test/fixtures/tone.* ~/Music/測試專輯/
run() { "$app/Contents/MacOS/OuOPlayer" > "look/$1.log" 2>&1 & pid=$!; }
shot() { screencapture -x "look/$1.png" || echo "no picture"; }

run first; sleep 20; shot 1-first
kill -0 $pid || { echo "OuOPlayer closed by itself"; cat look/first.log; exit 1; }
osascript -e 'tell application "System Events" to get name of every menu bar item of menu bar 1 of process "OuOPlayer"' || true
kill $pid; sleep 2

db=$(find ~/Library -name '*.db' -path '*ouoplayer*' 2>/dev/null | head -1)
echo "db: $db"
sqlite3 "$db" "select title, artist, duration_ms, uri from tracks" | tee look/tracks.txt
sqlite3 "$db" "insert or replace into settings(key,value) values ('onboarded','true'),('seen_version','0.1.0'),('backup_cleanup_asked','new install')" || true
run second; sleep 12; shot 2-home
kill -0 $pid || { echo "OuOPlayer closed by itself"; cat look/second.log; exit 1; }
kill $pid
cat look/*.log
