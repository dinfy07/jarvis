#!/bin/bash
# Jarvis installer for macOS 14+.
#   curl -fsSL https://raw.githubusercontent.com/dinfy07/jarvis/main/install.sh | bash
#   ./install.sh               install or update (downloads the ready app from GitHub Releases)
#   ./install.sh --source      build from source instead (needs Xcode Command Line Tools)
#   ./install.sh --uninstall   remove the app, its key, data, log and permissions
set -euo pipefail
REPO="dinfy07/jarvis"
BUNDLE="io.github.dinfy07.jarvis"
mode="install"
for a in "$@"; do
  case "$a" in
    --source) mode="source" ;;
    --uninstall) mode="uninstall" ;;
    -h|--help) sed -n '2,7p' "$0" 2>/dev/null || true; exit 0 ;;
    *) echo "Unknown option: $a" >&2; exit 64 ;;
  esac
done

step() { printf '\033[1;36m▸ %s\033[0m\n' "$*"; }
fail() { printf '\033[1;31m✗ %s\033[0m\n' "$*" >&2; exit 1; }

[[ "$(uname -s)" == Darwin ]] || fail "Jarvis works on macOS only. Windows version: see the README."
major="$(sw_vers -productVersion | cut -d. -f1)"
(( major >= 14 )) || fail "macOS 14 Sonoma or newer is needed (you have $(sw_vers -productVersion))."

if [[ "$mode" == uninstall ]]; then
  step "Removing Jarvis"
  pkill -x Jarvis 2>/dev/null || true
  rm -rf "/Applications/Jarvis.app" "$HOME/Applications/Jarvis.app"
  security delete-generic-password -s jarvis.gemini-api-key >/dev/null 2>&1 || true
  rm -rf "$HOME/Library/Application Support/Jarvis" "$HOME/Library/Logs/Jarvis"
  defaults delete "$BUNDLE" >/dev/null 2>&1 || true
  tccutil reset All "$BUNDLE" >/dev/null 2>&1 || true
  echo "Done. Jarvis, its Gemini key, files and permissions are removed."
  exit 0
fi

dest="/Applications"
[[ -w "$dest" ]] || { dest="$HOME/Applications"; mkdir -p "$dest"; }
work="$(mktemp -d "${TMPDIR:-/tmp}/jarvis-install.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
app=""

if [[ "$mode" == install ]]; then
  step "Downloading Jarvis from GitHub Releases"
  base="https://github.com/$REPO/releases/latest/download"
  if curl -fsSL "$base/Jarvis.zip" -o "$work/Jarvis.zip" && curl -fsSL "$base/Jarvis.zip.sha256" -o "$work/Jarvis.zip.sha256"; then
    want="$(awk '{print $1}' "$work/Jarvis.zip.sha256")"
    have="$(shasum -a 256 "$work/Jarvis.zip" | awk '{print $1}')"
    [[ -n "$want" && "$want" == "$have" ]] || fail "Checksum mismatch, the download is damaged. Try again."
    ditto -x -k "$work/Jarvis.zip" "$work/out"
    app="$work/out/Jarvis.app"
  else
    echo "No ready-made release found, building from source instead."
    mode="source"
  fi
fi

if [[ "$mode" == source ]]; then
  if ! xcrun --find swiftc >/dev/null 2>&1; then
    xcode-select --install >/dev/null 2>&1 || true
    fail "Install Xcode Command Line Tools in the window that opened, then run this installer again."
  fi
  here="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd || echo "")"
  if [[ -n "$here" && -f "$here/mac/build-app.sh" ]]; then
    src="$here"
  else
    step "Downloading the source code"
    curl -fsSL "https://github.com/$REPO/archive/refs/heads/main.tar.gz" | tar -xz -C "$work"
    src="$work/jarvis-main"
  fi
  step "Building (about a minute)"
  bash "$src/mac/build-app.sh" "$work/out" >/dev/null
  app="$work/out/Jarvis.app"
fi

[[ -d "$app" ]] || fail "Jarvis.app was not produced."
step "Installing to $dest"
pkill -x Jarvis 2>/dev/null && sleep 1 || true
rm -rf "$dest/Jarvis.app"
ditto "$app" "$dest/Jarvis.app"
xattr -dr com.apple.quarantine "$dest/Jarvis.app" 2>/dev/null || true
open "$dest/Jarvis.app"
cat <<MSG

✓ Jarvis is installed: $dest/Jarvis.app
  Next, in the Jarvis window: paste your Gemini API key (free: https://aistudio.google.com/apikey),
  then allow Microphone and Accessibility. Tap the right ⌥ Option key to talk.
  Uninstall: curl -fsSL https://raw.githubusercontent.com/$REPO/main/install.sh | bash -s -- --uninstall
MSG
