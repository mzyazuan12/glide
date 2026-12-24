#!/usr/bin/env bash
# Builds Glide (macOS 13+, Apple silicon or Intel). Needs the Xcode Command Line Tools.
#   bin/livedesk   the helper: sees the screen, moves the mouse, types
#   bin/player     the game player, started only while a game is played
#   Glide.app      the app, with everything it needs inside except Node
#
#   ./build.sh release   also makes dist/Glide.zip, with Node inside, to give to others
set -euo pipefail
# macOS remembers permissions for a signature. With a certificate of its own every
# version of Glide is the same app; without one ("-") each build is a new app to it.
# ~/.glide-signing (keychain, password, sha1) is made once and is not in this repository.
keys="${GLIDE_SIGNING:-$HOME/.glide-signing}"
identity=- chain=()
if [ -f "$keys/sha1" ]; then
  identity="$(cat "$keys/sha1")" chain=(--keychain "$keys/glide.keychain-db" --timestamp=none)
  security unlock-keychain -p "$(cat "$keys/password")" "$keys/glide.keychain-db"
elif [ "${1:-}" = release ]; then
  echo "A release needs Glide's certificate in $keys: everybody would lose their permissions without it." >&2
  exit 1
fi
seal() { codesign --force ${chain[@]+"${chain[@]}"} --sign "$identity" --identifier "$2" "$1"; }
root="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$root/bin"
work="$(mktemp -d)"
trap 'rm -rf "${work:?}"' EXIT

# Keep the helpers and app on the same deployment target even with a newer SDK.
minimum=$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$root/native/Glide-Info.plist")
xcrun clang -mmacosx-version-min="$minimum" -fobjc-arc -fmodules -O2 -Wall \
  "$root/native/livedesk.m" \
  -framework AppKit -framework AudioToolbox -framework AVFoundation -framework Carbon -framework CoreAudio -framework CoreGraphics -framework CoreMedia -framework CoreVideo -framework QuartzCore \
  -framework Foundation -framework ImageIO -framework Vision -framework ApplicationServices -weak_framework ScreenCaptureKit \
  -o "$work/livedesk"
seal "$work/livedesk" dev.glide.livedesk
mv -f "$work/livedesk" "$root/bin/livedesk"
echo "built bin/livedesk"

# The game player: a program of its own, started only while a game is played.
xcrun clang -mmacosx-version-min="$minimum" -fobjc-arc -fmodules -O2 -Wall \
  "$root/native/player.m" \
  -framework Accelerate -framework AppKit -framework CoreML -framework CoreMedia -framework CoreVideo -framework QuartzCore \
  -framework CoreGraphics -framework Foundation -weak_framework ScreenCaptureKit \
  -o "$work/player"
seal "$work/player" dev.glide.player
mv -f "$work/player" "$root/bin/player"
rm -rf "$root/bin/runner-sight.mlmodelc"
cp -R "$root/native/runner-sight.mlmodelc" "$root/bin/runner-sight.mlmodelc"
echo "built bin/player"

# The app. Its new speech recogniser needs macOS 26; an Xcode older than that
# does not know it yet, so its description is added from native/speech26.swiftinterface.
sdk="$(xcrun --sdk macosx --show-sdk-path)"
sdk_version="$(xcrun --sdk macosx --show-sdk-version | cut -d. -f1)"
system="$(sw_vers -productVersion | cut -d. -f1)"
arch="$(uname -m)"
swift=(xcrun swiftc -O -swift-version 5 -target "$arch-apple-macos$minimum" "$root"/native/app/*.swift)
built=""
if [ "$sdk_version" -ge 26 ]; then
  "${swift[@]}" -D SPEECH26 -o "$work/Glide" && built=1
elif [ "$system" -ge 26 ]; then
  from="$sdk/System/Library/Frameworks/Speech.framework" to="$work/kit/Speech.framework"
  mkdir -p "$to/Modules/Speech.swiftmodule"
  cp -RL "$from/Headers" "$to/Headers"
  cp "$from/Modules/module.modulemap" "$to/Modules/"
  cp "$from/Speech.tbd" "$to/"
  known="$from/Modules/Speech.swiftmodule/arm64e-apple-macos.swiftinterface"
  [ "$arch" = x86_64 ] && known="$from/Modules/Speech.swiftmodule/x86_64-apple-macos.swiftinterface"
  if { sed -E 's/arm64e-apple-macos/arm64-apple-macos/; s/ -target-variant [^ ]+//' "$known"; cat "$root/native/speech26.swiftinterface"; } > "$to/Modules/Speech.swiftmodule/$arch-apple-macos.swiftinterface" \
    && "${swift[@]}" -D SPEECH26 -F "$work/kit" -Xlinker -undefined -Xlinker dynamic_lookup -o "$work/Glide" 2>"$work/log"; then built=1; fi
fi
if [ -z "$built" ]; then
  # Without macOS 26's listening Glide still works, but nobody should ship or test that by accident.
  if [ -s "$work/log" ]; then grep -E "error" "$work/log" | head -5 >&2; echo "built without macOS 26's speech recogniser, because of the errors above" >&2; fi
  if [ "${1:-}" = release ]; then echo "a release needs macOS 26 or later to build" >&2; exit 1; fi
  "${swift[@]}" -o "$work/Glide"
fi

app="$work/Glide.app/Contents"
engine="$app/Resources/engine"
mkdir -p "$app/MacOS" "$engine/bin"
mv "$work/Glide" "$app/MacOS/Glide"
cp "$root/native/Glide-Info.plist" "$app/Info.plist"
cp -R "$root/src" "$engine/src"
cp "$root/package.json" "$root/LICENSE" "$engine/"
cp "$root/bin/livedesk" "$root/bin/player" "$engine/bin/"
cp -R "$root/bin/runner-sight.mlmodelc" "$engine/bin/runner-sight.mlmodelc"
[ -f "$root/native/Glide.icns" ] && cp "$root/native/Glide.icns" "$app/Resources/Glide.icns"
sign() {
  seal "$1" dev.glide.app
}

if [ "${1:-}" = release ]; then
  # A copy with Node in it, so nobody has to install anything.
  node="$(node -p process.execPath)"
  mkdir -p "$work/release" "$root/dist"
  cp -R "$work/Glide.app" "$work/release/Glide.app"
  inside="$work/release/Glide.app/Contents/Resources/engine"
  cp -L "$node" "$inside/bin/node"
  license="$(dirname "$(dirname "$node")")/LICENSE"
  [ -f "$license" ] || { echo "Node's licence was not found next to $node."; exit 1; }
  cp "$license" "$inside/bin/NODE-LICENSE"
  sign "$work/release/Glide.app"
  codesign --verify --deep --strict "$work/release/Glide.app"
  codesign -dr- "$work/release/Glide.app" 2>&1 | grep -qi "leaf = H\"$identity\"" || { echo "The release is not signed with Glide's certificate." >&2; exit 1; }
  rm -f "$root/dist/Glide.zip"
  ditto -c -k --norsrc --keepParent "$work/release/Glide.app" "$root/dist/Glide.zip"
  echo "built dist/Glide.zip ($(du -h "$root/dist/Glide.zip" | cut -f1 | tr -d ' '), $arch, Node $(node -v))"
fi

command -v node > "$engine/node-path" || echo "Node was not found. Install it from https://nodejs.org and run ./build.sh again."
sign "$work/Glide.app"
mkdir -p "$root/Glide.app"
rsync -a --delete "$work/Glide.app/" "$root/Glide.app/"
echo "built Glide.app"
