#!/bin/bash
# Run by .github/workflows/mac.yml: opens the built app on the build machine
# with a few songs in ~/Music, plays one, and takes pictures.
set -u
cd "$(dirname "$0")/.."
built=build/macos/Build/Products/Release/OuOPlayer.app
db="$HOME/Library/Application Support/com.ouo.ouoplayer/ouoplayer.db"
mkdir -p look ~/Music/測試專輯
cp test/fixtures/tone.* ~/Music/測試專輯/
# One long enough to be playing when the picture is taken.
say -o /tmp/long.aiff "$(yes 'one two three four five six seven eight nine ten' | head -12 | tr '\n' ' ')"
afconvert -f m4af -d aac /tmp/long.aiff ~/Music/測試專輯/長一點的歌.m4a

cat > /tmp/click.swift <<'S'
import CoreGraphics
import Foundation
let a = CommandLine.arguments.dropFirst().compactMap(Double.init)
let at = CGPoint(x: a[0], y: a[1])
for t: CGEventType in [.mouseMoved, .leftMouseDown, .leftMouseUp] {
  CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: at, mouseButton: .left)?.post(tap: .cghidEventTap)
  usleep(120000)
}
S
swiftc -o /tmp/click /tmp/click.swift
shot() { screencapture -x "look/$1.png" || echo "no picture"; }
alive() { kill -0 "$pid" 2> /dev/null || { echo "OuOPlayer closed by itself"; cat look/*.log; exit 1; }; }
start() { "$1/Contents/MacOS/OuOPlayer" > "look/$2.log" 2>&1 & pid=$!; sleep "$3"; osascript -e 'tell application "OuOPlayer" to activate' || true; sleep 3; alive; }

start "$built" first 15; shot first; kill $pid; sleep 2
sqlite3 "$db" "select title, artist, duration_ms, uri from tracks" | tee look/tracks.txt
sqlite3 "$db" "insert or replace into settings(key,value) values ('onboarded','true'),('seen_version','$(cat tool/mac_version)'),('backup_cleanup_asked','new install')"
start "$built" app 10
shot 1-home
/tmp/click 76 265; sleep 3; shot 2-library
/tmp/click 590 178; sleep 3; shot 3-songs
# The short ones last a second: the queue has to walk on to the long one.
/tmp/click 600 400; sleep 5; shot 4-playing
sleep 10; shot 5-later
alive
sqlite3 "$db" ".tables" "select * from settings where key like '%queue%' or key like '%position%'" | cut -c1-400 | tee look/after.txt
kill $pid; sleep 1
cat look/*.log
cat "$HOME/Library/Application Support/com.ouo.ouoplayer/debug_errors.txt" 2> /dev/null || true
