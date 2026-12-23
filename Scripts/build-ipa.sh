#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out="$PWD/build"
mkdir -p "$out"
args=(-project Legado.xcodeproj -scheme Legado -disableAutomaticPackageResolution)
if [[ -n "${DERIVED_DATA:-}" ]]; then args+=(-derivedDataPath "$DERIVED_DATA"); fi
xcodebuild "${args[@]}" -configuration Release -destination 'generic/platform=iOS' \
  -archivePath "$out/Legado.xcarchive" archive \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=""
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/Payload"
ditto "$out/Legado.xcarchive/Products/Applications/Legado.app" "$stage/Payload/Legado.app"
cd "$stage"
zip -qry -y Legado-unsigned.ipa Payload
unzip -tq Legado-unsigned.ipa
unzip -qq Legado-unsigned.ipa -d verify
app=verify/Payload/Legado.app
test "$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")" = io.elliottao.legado.app.ios
test -x "$app/Legado"
lipo "$app/Legado" -verify_arch arm64
test ! -e "$app/embedded.mobileprovision"
if codesign -dv "$app" 2>/dev/null || otool -l "$app/Legado" | grep 'LC_CODE_SIGNATURE'; then
  echo "Unexpected signature" >&2
  exit 1
fi
mv Legado-unsigned.ipa "$out/"
echo "Verified $out/Legado-unsigned.ipa"
