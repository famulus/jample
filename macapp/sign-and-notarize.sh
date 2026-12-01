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
#                   CONFIG=debug, whose signal hooks shouldn't ship). A universal app makes
#                   Jample-VERSION.dmg; one built with ARCH=arm64 or x86_64 gets -AppleSilicon or -Intel
#
# Without an identity and a profile it prints this help and changes nothing.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
IDENTITY="${1:-}"
PROFILE="${2:-}"
APP="${3:-$HERE/build/Jample.app}"
ENTITLEMENTS="$HERE/Support/Jample.entitlements"

if [[ -z "$IDENTITY" || -z "$PROFILE" ]]; then
  sed -n '2,14p' "$0" | sed 's/^# \{0,1\}//'
  exit 64
fi
# A SHA-1 from `security find-identity` works too; the checks below need the certificate's name.
if [[ "$IDENTITY" =~ ^[0-9A-Fa-f]{40}$ ]]; then
  IDENTITY="$(security find-identity -v -p codesigning | awk -v h="$IDENTITY" 'toupper($2)==toupper(h) { sub(/^[^"]*"/, ""); sub(/"$/, ""); print; exit }')"
  [[ -n "$IDENTITY" ]] || { echo "no codesigning identity with that SHA-1" >&2; exit 1; }
fi
# One runtime per architecture: Contents/Resources/runtime-arm64 and runtime-x86_64.
RUNTIMES=()
for dir in "$APP"/Contents/Resources/runtime-*; do
  if [[ -d "$dir" ]]; then RUNTIMES+=("$dir"); fi
done
((${#RUNTIMES[@]})) || { echo "no runtime in $APP; build it with macapp/build.sh" >&2; exit 1; }

sign() {
  codesign --force --timestamp --options runtime --sign "$IDENTITY" "$@"
}

# 1. Every Mach-O file in the runtime (found by content, not by name), inside out: libraries and
#    Ruby extensions first, then the executables (ruby, ffmpeg, the aubio tools). Each gets the
#    hardened runtime and a secure timestamp. All share one Team ID, so library validation lets
#    ruby load its extensions and dylibs without com.apple.security.cs.disable-library-validation.
echo "==> Finding Mach-O files in the runtime"
libs=(); exes=()
while IFS= read -r -d '' file; do
  kind="$(file -b "$file")"
  case "$kind" in
    Mach-O*) ;;
    *) continue ;;
  esac
  # Notarization rejects anything built against an SDK older than 10.9 (re-signing can't fix it).
  if otool -arch all -l "$file" | awk '$1=="sdk" && $2!="n/a" { split($2,v,"."); if (v[1]<10 || (v[1]==10 && v[2]<9)) bad=1 } END { exit !bad }'; then
    echo "error: $file was built against an SDK older than 10.9; leave it out of the app (macapp/build.sh TRIM)" >&2
    exit 1
  fi
  case "$kind" in
    *executable*) exes+=("$file") ;;
    *) libs+=("$file") ;;
  esac
done < <(find "${RUNTIMES[@]}" -type f -print0)

echo "==> Signing the runtime (${#libs[@]} libraries, ${#exes[@]} executables)"
for file in ${libs[@]+"${libs[@]}"} ${exes[@]+"${exes[@]}"}; do
  sign "$file"
done

# Every one must now carry this Developer ID, the hardened runtime and a secure timestamp.
for file in ${libs[@]+"${libs[@]}"} ${exes[@]+"${exes[@]}"}; do
  info="$(codesign -dvvv "$file" 2>&1)" || { echo "error: $file is not signed" >&2; exit 1; }
  grep -q "^Authority=$IDENTITY\$" <<<"$info" || { echo "error: $file is not signed by $IDENTITY" >&2; exit 1; }
  grep -q '^CodeDirectory .*flags=.*(runtime)' <<<"$info" || { echo "error: $file has no hardened runtime" >&2; exit 1; }
  grep -q '^Timestamp=' <<<"$info" || { echo "error: $file has no secure timestamp" >&2; exit 1; }
  codesign --verify --strict "$file" || { echo "error: $file fails codesign --verify" >&2; exit 1; }
done
echo "    signed and checked $(( ${#libs[@]} + ${#exes[@]} )) files"

# 2. The app itself, last, which seals everything inside it (the shell scripts in the runtime
#    included, as resources).
echo "==> Signing Jample.app"
sign --entitlements "$ENTITLEMENTS" "$APP"
codesign --verify --strict --deep --verbose=2 "$APP"

# 3. A DMG with the app and a link to /Applications, signed too.
echo "==> Making the DMG"
version="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")"
# A single-architecture build gets its own name, so it can't be mistaken for the universal one.
case "$(lipo -archs "$APP/Contents/MacOS/Jample")" in
  x86_64) suffix="-Intel" ;;
  arm64) suffix="-AppleSilicon" ;;
  *) suffix="" ;;
esac
dmg="$(dirname "$APP")/Jample-$version$suffix.dmg"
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
# The ticket can take a minute or two to show up after "Accepted"; until then stapling fails (65).
for attempt in 1 2 3 4 5 6 7 8 9 10; do
  xcrun stapler staple "$dmg" && break
  [[ $attempt == 10 ]] && { echo "error: stapling still failing; retry later with: xcrun stapler staple $dmg" >&2; exit 65; }
  sleep 20
done
xcrun stapler validate "$dmg"
spctl --assess --type open --context context:primary-signature --verbose "$dmg"
echo "Done: $dmg"
