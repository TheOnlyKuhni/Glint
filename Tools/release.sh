#!/bin/zsh
# Builds a Release of Glint, zips it, signs the zip for Sparkle and adds it to appcast.xml.
# Before running: raise MARKETING_VERSION (e.g. 0.2) and CURRENT_PROJECT_VERSION (+1) in Xcode,
# and add release notes to CHANGELOG.md. See docs/RELEASING.md.
# Optional: NOTARY_PROFILE=<notarytool keychain profile> notarizes the app (needs a Developer ID certificate).
# Usage: Tools/release.sh            builds and signs the zip only
#        Tools/release.sh --publish  also creates the GitHub release, pushes appcast.xml and updates the Homebrew tap
set -euo pipefail
PUBLISH=0
[[ ${1:-} == --publish ]] && PUBLISH=1
cd "$(dirname "$0")/.."
REPO=TheOnlyKuhni/Glint
DERIVED=build/DerivedData

# The generic destination builds for Apple silicon and Intel; without it, only for this Mac's architecture.
xcodebuild -project Glint.xcodeproj -scheme Glint -configuration Release -derivedDataPath $DERIVED \
  -destination 'generic/platform=macOS' -allowProvisioningUpdates build 2>&1 | grep -E "error:|BUILD (SUCCEEDED|FAILED)" | sort -u
APP=$DERIVED/Build/Products/Release/Glint.app
VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" "$APP/Contents/Info.plist")
BUILD=$(/usr/libexec/PlistBuddy -c "Print CFBundleVersion" "$APP/Contents/Info.plist")
KEY=$(/usr/libexec/PlistBuddy -c "Print SUPublicEDKey" "$APP/Contents/Info.plist" 2>/dev/null || true)
[[ -n $KEY ]] || { echo "SUPublicEDKey is empty in Config/Info.plist. See docs/RELEASING.md."; exit 1; }
if grep -q "<sparkle:version>$BUILD</sparkle:version>" appcast.xml; then
  echo "Build $BUILD is already in appcast.xml. Raise CURRENT_PROJECT_VERSION first."; exit 1
fi

mkdir -p releases
ZIP=releases/Glint-$VERSION.zip
rm -f "$ZIP"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"

if [[ -n ${NOTARY_PROFILE:-} ]]; then
  xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$APP"
  rm -f "$ZIP"
  ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"
fi

SPARKLE_BIN=$(find $DERIVED/SourcePackages/artifacts -type d -path "*Sparkle/bin" | head -1)
SIGNATURE=$("$SPARKLE_BIN/sign_update" "$ZIP")   # sparkle:edSignature="…" length="…"
URL="https://github.com/$REPO/releases/download/v$VERSION/Glint-$VERSION.zip"
DATE=$(LC_ALL=C date -u "+%a, %d %b %Y %H:%M:%S +0000")

python3 - "$VERSION" "$BUILD" "$URL" "$SIGNATURE" "$DATE" <<'PY'
import sys
version, build, url, signature, date = sys.argv[1:]
item = f"""    <item>
      <title>Version {version}</title>
      <pubDate>{date}</pubDate>
      <sparkle:version>{build}</sparkle:version>
      <sparkle:shortVersionString>{version}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>15.0</sparkle:minimumSystemVersion>
      <sparkle:releaseNotesLink>https://github.com/TheOnlyKuhni/Glint/releases/tag/v{version}</sparkle:releaseNotesLink>
      <enclosure url="{url}" type="application/octet-stream" {signature}/>
    </item>
"""
path = "appcast.xml"
text = open(path).read()
marker = "    <language>en</language>\n"
assert marker in text
open(path, "w").write(text.replace(marker, marker + item, 1))
PY

SHA=$(shasum -a 256 "$ZIP" | cut -d' ' -f1)
echo "Built $ZIP (version $VERSION, build $BUILD), sha256 $SHA"

if (( ! PUBLISH )); then
  echo "Not published. Run with --publish to create the GitHub release, push appcast.xml and update the Homebrew tap."
  exit 0
fi

[[ $(git branch --show-current) == main ]] || { echo "Publish from main."; exit 1; }

# The release comes first, so the feed and the cask never point at a missing file.
gh release create "v$VERSION" "$ZIP" --repo $REPO --title "Glint $VERSION" --notes "See CHANGELOG.md"
git add appcast.xml
git commit -m "Release $VERSION"
git push

# Homebrew tap: Casks/glint.rb in TheOnlyKuhni/homebrew-glint gets the new version and sha256.
TAP=$(mktemp -d)
trap 'rm -rf "$TAP"' EXIT
gh repo clone TheOnlyKuhni/homebrew-glint "$TAP" -- --quiet
python3 - "$TAP/Casks/glint.rb" "$VERSION" "$SHA" <<'PY'
import re, sys
path, version, sha = sys.argv[1:]
text = open(path).read()
text, n1 = re.subn(r'^(\s*version )"[^"]*"', lambda m: m.group(1) + f'"{version}"', text, count=1, flags=re.M)
text, n2 = re.subn(r'^(\s*sha256 )"[^"]*"', lambda m: m.group(1) + f'"{sha}"', text, count=1, flags=re.M)
assert n1 and n2, "version or sha256 line not found in Casks/glint.rb"
open(path, "w").write(text)
PY
if ! git -C "$TAP" diff --quiet; then
  git -C "$TAP" commit -am "glint $VERSION"
  git -C "$TAP" push
fi

echo "Published Glint $VERSION and updated the Homebrew tap."
