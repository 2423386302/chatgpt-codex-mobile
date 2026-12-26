#!/bin/bash
# Build an unsigned iPhone/iPad arm64 application. Signing is the recipient's step.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST="$ROOT/dist"
BUILD="$(mktemp -d "${TMPDIR:-/tmp}/chatgpt-remote-build.XXXXXX")"
trap 'rm -rf "$BUILD"' EXIT

if [[ "$(uname -s)" != Darwin ]]; then
  echo 'This build requires macOS with Xcode. Use the GitHub Actions iOS workflow.' >&2
  exit 1
fi
command -v xcodebuild >/dev/null
xcodebuild -version
mkdir -p "$DIST"

xcodebuild build \
  -project "$ROOT/ios/ChatGPTRemote.xcodeproj" \
  -scheme ChatGPTRemote \
  -configuration Release \
  -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$BUILD/DerivedData" \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=NO \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY='' \
  CODE_SIGN_ENTITLEMENTS='' \
  SWIFT_VERSION=5.0 \
  | tee "$BUILD/xcodebuild.log"

APP="$BUILD/DerivedData/Build/Products/Release-iphoneos/ChatGPTRemote.app"
[[ -d "$APP" ]] || { echo 'Missing built .app' >&2; exit 1; }
EXECUTABLE="$(/usr/libexec/PlistBuddy -c 'Print CFBundleExecutable' "$APP/Info.plist")"
[[ -n "$EXECUTABLE" && "$EXECUTABLE" != */* && -x "$APP/$EXECUTABLE" ]] || { echo 'Missing app executable' >&2; exit 1; }
file "$APP/$EXECUTABLE"
xcrun lipo -verify_arch arm64 "$APP/$EXECUTABLE"
[[ ! -e "$APP/embedded.mobileprovision" ]] || { echo 'Unexpected signing profile' >&2; exit 1; }

mkdir "$BUILD/Payload"
ditto "$APP" "$BUILD/Payload/ChatGPTRemote.app"
(cd "$BUILD" && /usr/bin/zip -qry ChatGPT-Remote-unsigned.ipa Payload)
/usr/bin/unzip -t "$BUILD/ChatGPT-Remote-unsigned.ipa"

# Preserve earlier delivered artifacts rather than overwriting them silently.
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
for name in ChatGPT-Remote-unsigned.ipa SHA256SUMS.txt; do
  if [[ -f "$DIST/$name" ]]; then cp -p "$DIST/$name" "$DIST/$name.$STAMP.bak"; fi
done
cp "$BUILD/ChatGPT-Remote-unsigned.ipa" "$DIST/.ChatGPT-Remote-unsigned.ipa.tmp"
mv "$DIST/.ChatGPT-Remote-unsigned.ipa.tmp" "$DIST/ChatGPT-Remote-unsigned.ipa"
(cd "$DIST" && shasum -a 256 ChatGPT-Remote-unsigned.ipa > .SHA256SUMS.txt.tmp && mv .SHA256SUMS.txt.tmp SHA256SUMS.txt && shasum -a 256 -c SHA256SUMS.txt)
echo "Unsigned IPA: $DIST/ChatGPT-Remote-unsigned.ipa"
echo 'Sign this IPA with your own Apple credentials before installing; no APNs entitlement is required.'
