#!/usr/bin/env bash
# Builds bin/livedesk (macOS 13+, Apple silicon or Intel). Needs the Xcode Command Line Tools.
set -euo pipefail
root="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$root/bin"
xcrun clang -fobjc-arc -fmodules -O2 -Wall \
  "$root/native/livedesk.m" \
  -framework AppKit -framework AVFoundation -framework Carbon -framework CoreGraphics -framework CoreMedia -framework CoreVideo -framework QuartzCore \
  -framework Foundation -framework ImageIO -framework ApplicationServices -weak_framework ScreenCaptureKit \
  -o "$root/bin/livedesk.tmp"
codesign --force --sign - --identifier dev.glide.livedesk "$root/bin/livedesk.tmp" >/dev/null
mv -f "$root/bin/livedesk.tmp" "$root/bin/livedesk"
echo "built $root/bin/livedesk"
