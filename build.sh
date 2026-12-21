#!/usr/bin/env bash
# Builds Glide (macOS 13+, Apple silicon or Intel). Needs the Xcode Command Line Tools.
#   bin/livedesk   the helper: sees the screen, moves the mouse, types
#   Glide.app      the glass bar, with everything it needs inside except Node
set -euo pipefail
root="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$root/bin"
work="$(mktemp -d)"
trap 'rm -rf "${work:?}"' EXIT

xcrun clang -fobjc-arc -fmodules -O2 -Wall \
  "$root/native/livedesk.m" \
  -framework AppKit -framework AVFoundation -framework Carbon -framework CoreGraphics -framework CoreMedia -framework CoreVideo -framework QuartzCore \
  -framework Foundation -framework ImageIO -framework ApplicationServices -weak_framework ScreenCaptureKit \
  -o "$work/livedesk"
codesign --force --sign - --identifier dev.glide.livedesk "$work/livedesk" 2>/dev/null
mv -f "$work/livedesk" "$root/bin/livedesk"
echo "built bin/livedesk"

# The bar. Its new speech recogniser needs macOS 26; an Xcode older than that
# does not know it yet, so its description is added from native/speech26.swiftinterface.
sdk="$(xcrun --sdk macosx --show-sdk-path)"
sdk_version="$(xcrun --sdk macosx --show-sdk-version | cut -d. -f1)"
system="$(sw_vers -productVersion | cut -d. -f1)"
arch="$(uname -m)"
bar=(xcrun swiftc -O -swift-version 5 -target "$arch-apple-macos13.0" "$root/native/glide-bar.swift")
built=""
if [ "$sdk_version" -ge 26 ]; then
  "${bar[@]}" -D SPEECH26 -o "$work/Glide" && built=1
elif [ "$system" -ge 26 ]; then
  from="$sdk/System/Library/Frameworks/Speech.framework" to="$work/kit/Speech.framework"
  mkdir -p "$to/Modules/Speech.swiftmodule"
  cp -RL "$from/Headers" "$to/Headers"
  cp "$from/Modules/module.modulemap" "$to/Modules/"
  cp "$from/Speech.tbd" "$to/"
  known="$from/Modules/Speech.swiftmodule/arm64e-apple-macos.swiftinterface"
  [ "$arch" = x86_64 ] && known="$from/Modules/Speech.swiftmodule/x86_64-apple-macos.swiftinterface"
  if { sed -E 's/arm64e-apple-macos/arm64-apple-macos/; s/ -target-variant [^ ]+//' "$known"; cat "$root/native/speech26.swiftinterface"; } > "$to/Modules/Speech.swiftmodule/$arch-apple-macos.swiftinterface" \
    && "${bar[@]}" -D SPEECH26 -F "$work/kit" -Xlinker -undefined -Xlinker dynamic_lookup -o "$work/Glide" 2>"$work/log"; then built=1; fi
fi
[ -n "$built" ] || "${bar[@]}" -o "$work/Glide"

app="$work/Glide.app/Contents"
mkdir -p "$app/MacOS" "$app/Resources/engine/bin"
mv "$work/Glide" "$app/MacOS/Glide"
cp "$root/native/Glide-Info.plist" "$app/Info.plist"
cp -R "$root/src" "$app/Resources/engine/src"
cp "$root/bin/livedesk" "$app/Resources/engine/bin/livedesk"
command -v node > "$app/Resources/engine/node-path" || echo "Node was not found. Install it from https://nodejs.org and run ./build.sh again."
[ -f "$root/native/Glide.icns" ] && cp "$root/native/Glide.icns" "$app/Resources/Glide.icns"
codesign --force --sign - --identifier dev.glide.livedesk "$app/Resources/engine/bin/livedesk" 2>/dev/null
codesign --force --sign - --identifier dev.glide.app "$work/Glide.app" 2>/dev/null
mkdir -p "$root/Glide.app"
rsync -a --delete "$work/Glide.app/" "$root/Glide.app/"
echo "built Glide.app"
