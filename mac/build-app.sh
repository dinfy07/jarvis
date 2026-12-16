#!/bin/bash
# Build Jarvis.app from source: mac/build-app.sh [OUTPUT_DIR]   (default: ./build)
# Needs macOS 14+ and Xcode Command Line Tools (xcode-select --install). Universal: Apple Silicon and Intel.
# Shaders are compiled from a string at launch, so no Metal toolchain is needed.
set -euo pipefail
[[ "$(uname -s)" = Darwin ]] || { echo "Jarvis builds on macOS only" >&2; exit 1; }
src="$(cd "$(dirname "$0")" && pwd)"
out="${1:-$src/../build}"
version="${JARVIS_VERSION:-$(cat "$src/../VERSION" 2>/dev/null || echo 0.0.0)}"
files=(main.swift Config.swift KeyCheck.swift Onboarding.swift Gate.swift Orb.swift Shaders.swift Voice.swift Tools.swift Chat.swift Engine.swift Executor.swift Profile.swift)
for f in "${files[@]}"; do [[ -f "$src/$f" ]] || { echo "Missing $f" >&2; exit 1; }; done
xcrun --find swiftc >/dev/null 2>&1 || { echo "Install Xcode Command Line Tools first: xcode-select --install" >&2; exit 1; }
mkdir -p "$out"
stage="$(mktemp -d "${TMPDIR:-/tmp}/jarvis-app.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
# Prompt, tool schemas and models shared with the Windows version (shared/), embedded as Swift strings.
shared="$src/../shared"
for f in prompt.txt tools.json config.json; do [[ -f "$shared/$f" ]] || { echo "Missing shared/$f" >&2; exit 1; }; done
{
  printf 'let sharedPrompt = #"""\n'; cat "$shared/prompt.txt"; printf '\n"""#\n'
  printf 'let sharedToolsJSON = #"""\n'; cat "$shared/tools.json"; printf '\n"""#\n'
  printf 'let sharedConfigJSON = #"""\n'; cat "$shared/config.json"; printf '\n"""#\n'
} > "$stage/SharedData.swift"
root="$stage/Jarvis.app/Contents"
mkdir -p "$root/MacOS" "$root/Resources"
archs=(arm64 x86_64)
[[ "${JARVIS_ARCH:-}" != "" ]] && archs=("$JARVIS_ARCH")
bins=()
for a in "${archs[@]}"; do
  xcrun swiftc -O -swift-version 5 -target "$a-apple-macosx14.0" -o "$stage/Jarvis-$a" "${files[@]/#/$src/}" "$stage/SharedData.swift"
  bins+=("$stage/Jarvis-$a")
done
lipo -create "${bins[@]}" -output "$root/MacOS/Jarvis"
[[ -f "$src/AppIcon.icns" ]] && cp "$src/AppIcon.icns" "$root/Resources/AppIcon.icns"
cat > "$root/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>${JARVIS_BUNDLE_ID:-io.github.dinfy07.jarvis}</string>
  <key>CFBundleName</key><string>Jarvis</string>
  <key>CFBundleDisplayName</key><string>Jarvis</string>
  <key>CFBundleExecutable</key><string>Jarvis</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$version</string>
  <key>CFBundleVersion</key><string>$version</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHumanReadableCopyright</key><string>MIT License</string>
  <key>NSMicrophoneUsageDescription</key><string>Jarvis listens to your voice commands only while the orb is on. · Джарвис слушает команды, только пока сфера включена. · Джарвис шар қосулы кезде ғана командаларды тыңдайды.</string>
</dict>
</plist>
PLIST
# Ad-hoc signature by default. JARVIS_SIGN="Developer ID Application: …" signs with your own certificate.
codesign --force --sign "${JARVIS_SIGN:--}" "$stage/Jarvis.app" >/dev/null
rm -rf "$out/Jarvis.app"
mv "$stage/Jarvis.app" "$out/Jarvis.app"
echo "$out/Jarvis.app"
