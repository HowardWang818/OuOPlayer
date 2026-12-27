#!/bin/bash
# Builds the Mac version on any Mac with Xcode 26 or newer:
#
#   curl -fsSL https://raw.githubusercontent.com/HowardWang818/OuOPlayer/mac/tool/mac_build.sh | bash
#
# Everything it needs besides Xcode (Flutter, CocoaPods, the source) goes into
# ~/OuOPlayer-build; no password, nothing else on the Mac is changed. Delete
# that folder to undo it. GitHub (.github/workflows/mac.yml) runs the same file.
set -euo pipefail
export LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8

FLUTTER_VERSION=3.47.7
FLUTTER_SHA_x86_64=17d39b000a5d0681e3f7b61a105a36f6f31dd41ab9073f625fd466f38035f901
FLUTTER_SHA_arm64=dd9da574c3168460550117eb0e8dd0313ae934fabf64a82a6d557fff5fd1422e
PODS_VERSION=1.16.2

main() {
  local work="${OUO_WORK:-$HOME/OuOPlayer-build}" src="${OUO_SRC:-}"
  mkdir -p "$work"

  echo "1/5 檢查 Xcode"
  if ! xcodebuild -version > /dev/null 2>&1; then
    [ -d /Applications/Xcode.app ] || { echo "找不到 Xcode，請先安裝後再執行一次"; exit 1; }
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
  fi
  xcodebuild -version 2> /dev/null || { echo "請先打開 Xcode 一次，按同意並等它準備好，再執行一次"; exit 1; }
  local major; major=$(xcodebuild -version | sed -n 's/^Xcode \([0-9]*\).*/\1/p')
  [ "$major" -ge 26 ] || { echo "Xcode 太舊，需要 26 以上"; exit 1; }
  xcodebuild -checkFirstLaunchStatus || { echo "請先打開 Xcode 一次，按同意並等它準備好，再執行一次"; exit 1; }

  echo "2/5 準備 Flutter $FLUTTER_VERSION"
  if [ "$(cat "$work/flutter.version" 2> /dev/null || true)" != "$FLUTTER_VERSION" ]; then
    local arch file sha; arch=$(uname -m)
    file=flutter_macos_$FLUTTER_VERSION-stable.zip
    if [ "$arch" = arm64 ]; then file=flutter_macos_arm64_$FLUTTER_VERSION-stable.zip; fi
    sha=FLUTTER_SHA_$arch
    curl -fsSL "https://storage.googleapis.com/flutter_infra_release/releases/stable/macos/$file" -o "$work/flutter.zip"
    echo "${!sha}  $work/flutter.zip" | shasum -a 256 -c - > /dev/null
    rm -rf "$work/flutter"
    ditto -xk "$work/flutter.zip" "$work"
    rm "$work/flutter.zip"
    echo "$FLUTTER_VERSION" > "$work/flutter.version"
  fi
  export PATH="$work/flutter/bin:$PATH"

  echo "3/5 準備 CocoaPods"
  if [ -n "${OUO_OWN_PODS:-}" ] || ! command -v pod > /dev/null; then
    export GEM_HOME="$work/gems" GEM_PATH="$work/gems"
    export PATH="$work/gems/bin:/usr/bin:$PATH"
    if [ ! -x "$work/gems/bin/pod" ]; then
      # The Mac's own Ruby is 2.6: the last versions that still run on it.
      /usr/bin/gem install --no-document ffi -v 1.16.3
      /usr/bin/gem install --no-document securerandom -v 0.3.2
      /usr/bin/gem install --no-document zeitwerk -v 2.6.18
      /usr/bin/gem install --no-document drb -v 2.0.6
      /usr/bin/gem install --no-document activesupport -v 6.1.7.10
      /usr/bin/gem install --no-document cocoapods -v "$PODS_VERSION"
    fi
  fi
  echo "CocoaPods $(pod --version)"

  echo "4/5 建置"
  if [ -z "$src" ]; then
    src="$work/src"
    if [ -d "$src/.git" ]; then
      git -C "$src" fetch --quiet --depth 1 origin mac && git -C "$src" checkout --quiet --force FETCH_HEAD
    else
      git clone --quiet --depth 1 -b mac https://github.com/HowardWang818/OuOPlayer.git "$src"
    fi
  fi
  cd "$src"
  local version; version=$(cat tool/mac_version)
  flutter pub get --enforce-lockfile > /dev/null
  flutter build macos --release --build-name "$version" --build-number "${GITHUB_RUN_NUMBER:-1}" --dart-define=OUO_VERSION="$version"

  echo "5/5 打包"
  local app=build/macos/Build/Products/Release/OuOPlayer.app dmg="$work/OuOPlayer-$version-mac.dmg" stage="$work/dmg"
  codesign --force --deep --sign - "$app"
  codesign --verify --deep --strict "$app"
  echo "晶片：$(lipo -archs "$app/Contents/MacOS/OuOPlayer")"
  rm -rf "$stage" "$dmg"; mkdir "$stage"
  ditto "$app" "$stage/OuOPlayer.app"; ln -s /Applications "$stage/Applications"
  hdiutil create -quiet -volname OuOPlayer -srcfolder "$stage" -format UDZO "$dmg"
  rm -rf "$stage"
  ls -lh "$dmg"; shasum -a 256 "$dmg"
  echo "完成：$dmg"
  [ -n "${CI:-}" ] || open -R "$dmg"
}

main "$@"
