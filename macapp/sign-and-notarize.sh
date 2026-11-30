#!/usr/bin/env bash
# Signs Jample.app with a Developer ID, packs it in a DMG, notarizes and staples it, so it opens
# on other Macs without Gatekeeper warnings. See "Signing and distribution" in macapp/README.md.
#
#   macapp/sign-and-notarize.sh "Developer ID Application: Name (TEAMID)" NOTARY_PROFILE [APP]
#
#   identity        a Developer ID Application certificate in your login keychain
#                   (`security find-identity -v -p codesigning` lists them)
#   notary profile  credentials saved once with
#                   `xcrun notarytool store-credentials NOTARY_PROFILE --apple-id ... --team-id ...`
#   APP             default macapp/build/Jample.app; build it as a release (macapp/build.sh, not
#                   CONFIG=debug, whose signal hooks shouldn't ship)
#
# Without an identity and a profile it prints this help and changes nothing.
#
# UNTESTED: written before a Developer ID certificate was available. Expect to adjust it on the
# first real run.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
IDENTITY="${1:-}"
PROFILE="${2:-}"
APP="${3:-$HERE/build/Jample.app}"
ENTITLEMENTS="$HERE/Support/Jample.entitlements"

if [[ -z "$IDENTITY" || -z "$PROFILE" ]]; then
  sed -n '2,17p' "$0" | sed 's/^# \{0,1\}//'
  exit 64
fi
[[ -d "$APP/Contents/Resources/runtime" ]] || { echo "no runtime in $APP; build it with macapp/build.sh" >&2; exit 1; }

sign() {
  codesign --force --timestamp --options runtime --sign "$IDENTITY" "$@"
}

# 1. Every Mach-O file in the runtime, inside out: libraries and Ruby extensions first, then the
#    executables (ruby, ffmpeg, the aubio tools). Each gets the hardened runtime and a secure
#    timestamp. All share one Team ID, so library validation lets ruby load its extensions and
#    dylibs without com.apple.security.cs.disable-library-validation.
echo "==> Signing the runtime"
macho=()
while IFS= read -r -d '' file; do
  file -b "$file" | grep -q '^Mach-O' && macho+=("$file")
done < <(find "$APP/Contents/Resources/runtime" -type f \( -name '*.dylib' -o -name '*.bundle' -o -perm -u+x \) -print0)
for file in "${macho[@]}"; do
  case "$file" in *.dylib|*.bundle) sign "$file" ;; esac
done
for file in "${macho[@]}"; do
  case "$file" in *.dylib|*.bundle) ;; *) sign "$file" ;; esac
done
echo "    signed ${#macho[@]} files"

# 2. The app itself, last, which seals everything inside it (the shell scripts in the runtime
#    included, as resources).
echo "==> Signing Jample.app"
sign --entitlements "$ENTITLEMENTS" "$APP"
codesign --verify --strict --deep --verbose=2 "$APP"

# 3. A DMG with the app and a link to /Applications, signed too.
echo "==> Making the DMG"
version="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")"
dmg="$(dirname "$APP")/Jample-$version.dmg"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
cp -R "$APP" "$stage/"
ln -s /Applications "$stage/Applications"
rm -f "$dmg"
hdiutil create -volname "Jample" -srcfolder "$stage" -format UDZO -ov "$dmg" >/dev/null
sign "$dmg"

# 4. Notarize (Apple scans it; a few minutes) and staple the ticket so it opens offline.
echo "==> Notarizing $dmg"
xcrun notarytool submit "$dmg" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$dmg"
xcrun stapler validate "$dmg"
spctl --assess --type open --context context:primary-signature --verbose "$dmg"
echo "Done: $dmg"
