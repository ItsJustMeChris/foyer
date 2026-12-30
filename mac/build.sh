#!/bin/sh
# Builds Foyer.app. Usage: ./build.sh [Debug|Release|Dev]
# Dev is a Debug build with its own name, settings and folder, so it can run beside the real app.
set -e
cd "$(dirname "$0")"
config="${1:-Debug}"; out=build/dd; log=build/build.log; id=app.foyer.mac
if [ "$config" = Dev ]; then config=Debug; out=build/dev; log=build/dev.log; id=app.foyer.dev; fi
cp ../shared/channels.json FoyerKit/Sources/FoyerKit/Resources/channels.json
xcodegen -q
xcodebuild -project Foyer.xcodeproj -scheme Foyer -configuration "$config" -derivedDataPath "$out" \
  -clonedSourcePackagesDirPath build/spm -destination 'platform=macOS,arch=arm64' FOYER_BUNDLE_ID="$id" build > "$log" 2>&1 || {
  grep -E 'error:' "$log" | sort -u; exit 1; }
grep -E 'warning:' "$log" | grep '/App/\|/FoyerKit/' | sort -u || true
echo "Built $out/Build/Products/$config/Foyer.app"
