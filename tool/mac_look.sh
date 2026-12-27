#!/bin/bash
# Run by .github/workflows/mac.yml: opens the built app on the build machine
# with a few songs in ~/Music, plays one, and takes pictures; once as built
# and once with Flutter's other renderer.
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

look() { # app, name
  start "$1" "$2" 10
  shot "$2-1-home"
  /tmp/click 76 265; sleep 3; shot "$2-2-library"
  /tmp/click 600 "${SONG_Y:-330}"; sleep 4; shot "$2-3-playing"
  alive; kill $pid; sleep 2
}

start "$built" first 15; shot first; kill $pid; sleep 2
sqlite3 "$db" "select title, artist, duration_ms, uri from tracks" | tee look/tracks.txt
sqlite3 "$db" "insert or replace into settings(key,value) values ('onboarded','true'),('seen_version','$(cat tool/mac_version)'),('backup_cleanup_asked','new install')"
look "$built" built

ditto "$built" /tmp/OuOPlayer.app
now=$(/usr/libexec/PlistBuddy -c "Print :FLTEnableImpeller" /tmp/OuOPlayer.app/Contents/Info.plist 2> /dev/null || echo true)
/usr/libexec/PlistBuddy -c "Delete :FLTEnableImpeller" /tmp/OuOPlayer.app/Contents/Info.plist 2> /dev/null
/usr/libexec/PlistBuddy -c "Add :FLTEnableImpeller bool $([ "$now" = true ] && echo false || echo true)" /tmp/OuOPlayer.app/Contents/Info.plist
codesign --force --deep --sign - /tmp/OuOPlayer.app
look /tmp/OuOPlayer.app other
cat look/*.log
cat "$HOME/Library/Application Support/com.ouo.ouoplayer/debug_errors.txt" 2> /dev/null || true
