#!/usr/bin/env bash
# Builds Jample.app into macapp/build/. Needs only the Xcode Command Line Tools (swift, iconutil).
#
#   macapp/build.sh            # release build -> macapp/build/Jample.app
#   macapp/build.sh --open     # same, then launch it
#   CONFIG=debug macapp/build.sh   # debug build with test hooks (see DebugHooks.swift)
#
# The app bundles the native server runtime from macapp/build/runtime (build it first with
# macapp/build-runtime.sh, and rebuild the app after changing it). The build is unsigned apart
# from an ad-hoc signature; see macapp/README.md for signing and notarizing.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
OUT="$HERE/build"
APP="$OUT/Jample.app"
VERSION="${JAMPLE_APP_VERSION:-0.1.0}"
CONFIG="${CONFIG:-release}"   # CONFIG=debug adds the test hooks in Sources/Jample/DebugHooks.swift
BUILD="$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo dev)"

RUNTIME="${JAMPLE_RUNTIME_DIR:-$OUT/runtime}"
[[ -x "$RUNTIME/bin/jample-server" ]] ||
  { echo "build.sh: no server runtime at $RUNTIME; run macapp/build-runtime.sh first" >&2; exit 1; }

cd "$HERE"
swift build -c "$CONFIG" --arch arm64
BIN="$(swift build -c "$CONFIG" --arch arm64 --show-bin-path)/Jample"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Jample"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" Support/Info.plist > "$APP/Contents/Info.plist"
# Trimmed on the way in: what's only needed to compile native gems (Ruby's headers and static
# library), caches, the test/spec/doc folders of gems, and gems Ruby ships that Jample never
# loads. macapp/build/runtime keeps all of it, so its gems step can still build extensions.
UNUSED_RUBY_GEMS=(rbs typeprof debug test-unit power_assert repl_type_completor)
TRIM=(--exclude='/ruby/include/' --exclude='/ruby/lib/libruby*-static.a' --exclude='/ruby/lib/pkgconfig/'
      --exclude='/ruby/share/' --exclude='/ruby/lib/ruby/gems/*/cache/'
      --exclude='/app/vendor/bundle/ruby/*/gems/*/test/' --exclude='/app/vendor/bundle/ruby/*/gems/*/spec/'
      --exclude='/app/vendor/bundle/ruby/*/gems/*/doc/' --exclude='/app/vendor/bundle/ruby/*/gems/*/docs/')
for gem in "${UNUSED_RUBY_GEMS[@]}"; do
  TRIM+=(--exclude="/ruby/lib/ruby/gems/*/gems/$gem-[0-9]*/"
         --exclude="/ruby/lib/ruby/gems/*/specifications/$gem-[0-9]*.gemspec"
         --exclude="/ruby/lib/ruby/gems/*/extensions/*/*/$gem-[0-9]*/")
done
TRIM+=(--exclude='/ruby/bin/rbs' --exclude='/ruby/bin/typeprof' --exclude='/ruby/bin/rdbg')
# rb-fsevent (via listen, which only development mode loads) ships a prebuilt fsevent_watch built
# against a pre-10.9 SDK with a signature notarization rejects; production never runs it.
TRIM+=(--exclude='/app/vendor/bundle/ruby/*/gems/rb-fsevent-*/bin/fsevent_watch')
rsync -a --delete --delete-excluded "${TRIM[@]}" "$RUNTIME/" "$APP/Contents/Resources/runtime/"
# The Max for Live device, for File > Install Ableton Device…. The .js must stay next to the .amxd.
mkdir -p "$APP/Contents/Resources/MaxDevice"
cp "$ROOT/m4l/JampleThin.amxd" "$ROOT/m4l/jample_reveal.js" "$APP/Contents/Resources/MaxDevice/"

ICONSET="$OUT/Jample.iconset"
if [[ ! -f "$OUT/Jample.icns" || Support/make-icon.swift -nt "$OUT/Jample.icns" ]]; then
  rm -rf "$ICONSET"
  swift Support/make-icon.swift "$ICONSET"
  iconutil -c icns "$ICONSET" -o "$OUT/Jample.icns"
  rm -rf "$ICONSET"
fi
cp "$OUT/Jample.icns" "$APP/Contents/Resources/Jample.icns"

# Ad-hoc signature: required to run on Apple Silicon. Not a Developer ID signature.
codesign --force --sign - "$APP"
echo "Built $APP"
[[ "${1:-}" == "--open" ]] && open "$APP"
exit 0
