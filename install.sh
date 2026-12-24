#!/usr/bin/env bash
# Puts the newest Glide into your Applications folder and opens it.
#   curl -fsSL https://raw.githubusercontent.com/mzyazuan12/glide/main/install.sh | bash
set -euo pipefail

# Request a full quit only from the copy we are replacing. A quit request
# returns before macOS has removed the old process from Launch Services.
quit_installed_glide() {
  local pids pid attempt
  pids=$(osascript -l JavaScript - "$1" <<'JXA'
ObjC.import("AppKit")
function run(argv) {
  const apps = $.NSRunningApplication.runningApplicationsWithBundleIdentifier("dev.glide.app")
  const pids = []
  for (let i = 0; i < apps.count; i++) {
    const app = apps.objectAtIndex(i)
    if (ObjC.unwrap(app.bundleURL.path) !== argv[0]) continue
    pids.push(app.processIdentifier)
    app.terminate
  }
  return pids.join(" ")
}
JXA
  )
  for pid in $pids; do
    [[ "$pid" =~ ^[1-9][0-9]*$ ]] || return 1
    for ((attempt=0; attempt<100; attempt++)); do
      kill -0 "$pid" 2>/dev/null || break
      sleep 0.1
    done
    if kill -0 "$pid" 2>/dev/null; then
      echo "Glide is still running. Quit it completely with Option-Command-Q and try again. Your current copy is unchanged." >&2
      return 1
    fi
  done
}

launch_glide() {
  local delay error
  # A stale launch record can briefly return procNotFound (-600). Use
  # ordinary open on every attempt so an existing instance is reused.
  for delay in 0 0.3 1 2; do
    if [ "$delay" != 0 ]; then sleep "$delay"; fi
    if error=$(open "$1" 2>&1); then return 0; fi
    case "$error" in *-600*) ;; *) break ;; esac
  done
  printf '%s\nGlide is installed. Open %s from Finder. No need to reinstall.\n' "$error" "$1" >&2
  return 1
}

main() {
  [ "$(uname)" = Darwin ] || { echo "Glide runs on a Mac."; exit 1; }
  [ "$(uname -m)" = arm64 ] || { echo "The ready-made app is for Macs with Apple silicon. On an Intel Mac, build it: https://github.com/mzyazuan12/glide#build-it-yourself"; exit 1; }
  [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 13 ] || { echo "Glide needs macOS 13 or later."; exit 1; }
  to=/Applications
  [ -w "$to" ] || { to="$HOME/Applications"; mkdir -p "$to"; }
  app="$to/Glide.app"
  work="$(mktemp -d "$to/.glide-install.XXXXXXXX")"
  trap 'if [ -d "$work/old" ] && [ ! -e "$app" ]; then mv "$work/old" "$app" || exit 1; fi; rm -rf "${work:?}"' EXIT
  echo "Downloading Glide…"
  curl -fL --progress-bar -o "$work/Glide.zip" https://github.com/mzyazuan12/glide/releases/latest/download/Glide.zip
  ditto -x -k "$work/Glide.zip" "$work/new"
  new="$work/new/Glide.app"
  codesign --verify --deep --strict "$new"
  if [ -d "$app" ] && [ -x "$app/Contents/MacOS/Glide" ] &&
      codesign --verify --deep --strict "$app" 2>/dev/null && diff -qr "$new" "$app" >/dev/null; then
    echo "Glide is already up to date. Opening it…"
  else
    if [ -d "$app" ]; then
      quit_installed_glide "$app"
      mv "$app" "$work/old"
    fi
    mv "$new" "$app"
    echo "Glide is in $to. Opening it…"
  fi
  launch_glide "$app"
}
main
