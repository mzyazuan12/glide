#!/usr/bin/env bash
# Puts the newest Glide into your Applications folder and opens it.
#   curl -fsSL https://raw.githubusercontent.com/mzyazuan12/glide/main/install.sh | bash
set -euo pipefail
main() {
  [ "$(uname)" = Darwin ] || { echo "Glide runs on a Mac."; exit 1; }
  [ "$(uname -m)" = arm64 ] || { echo "The ready-made app is for Macs with Apple silicon. On an Intel Mac, build it: https://github.com/mzyazuan12/glide#build-it-yourself"; exit 1; }
  [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 13 ] || { echo "Glide needs macOS 13 or later."; exit 1; }
  work="$(mktemp -d)"
  trap 'rm -rf "${work:?}"' EXIT
  to=/Applications
  [ -w "$to" ] || { to="$HOME/Applications"; mkdir -p "$to"; }
  echo "Downloading Glide…"
  curl -fL --progress-bar -o "$work/Glide.zip" https://github.com/mzyazuan12/glide/releases/latest/download/Glide.zip
  ditto -x -k "$work/Glide.zip" "$work/new"
  codesign --verify --deep "$work/new/Glide.app"
  osascript -e 'if application id "dev.glide.app" is running then tell application id "dev.glide.app" to quit' >/dev/null 2>&1 || true
  if [ -d "$to/Glide.app" ]; then mv "$to/Glide.app" "$work/old"; fi
  mv "$work/new/Glide.app" "$to/Glide.app"
  echo "Glide is in $to. Opening it…"
  open "$to/Glide.app"
}
main
