#!/usr/bin/env bash
# Builds Jample.app into macapp/build/. Needs only the Xcode Command Line Tools (swift, iconutil).
#
#   macapp/build.sh            # release build -> macapp/build/Jample.app
#   macapp/build.sh --open     # same, then launch it
#   CONFIG=debug macapp/build.sh   # debug build with test hooks (see DebugHooks.swift)
#   ARCH=arm64 macapp/build.sh     # Apple Silicon only (quicker; no Intel runtime needed)
#
# The app is universal: it runs natively on Apple Silicon and Intel Macs. It bundles both native
# server runtimes, macapp/build/runtime (arm64) and macapp/build/runtime-x86_64, as
# Contents/Resources/runtime-arm64 and runtime-x86_64, and the app starts the one for the Mac it's
# on. Build them first with macapp/build-runtime.sh and `ARCH=x86_64 macapp/build-runtime.sh`, and
# rebuild the app after changing them. A runtime can't be made universal itself: gems install into
# per-platform folders, so the two stay side by side. The build is unsigned apart
# from an ad-hoc signature; see macapp/README.md for signing and notarizing.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
OUT="$HERE/build"
APP="$OUT/Jample.app"
# universal (the default), or arm64 or x86_64 for an app with just that one.
ARCH="${ARCH:-universal}"
case "$ARCH" in
  universal) ARCHS=(arm64 x86_64) ;;
  arm64|x86_64) ARCHS=("$ARCH") ;;
  *) echo "build.sh: ARCH must be universal, arm64 or x86_64, not $ARCH" >&2; exit 64 ;;
esac
VERSION="${JAMPLE_APP_VERSION:-0.1.0}"
CONFIG="${CONFIG:-release}"   # CONFIG=debug adds the test hooks in Sources/Jample/DebugHooks.swift
BUILD="$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo dev)"

# Each architecture's runtime folder. JAMPLE_RUNTIME_DIR overrides it for a single-arch build.
runtime_for() {
  if [[ ${#ARCHS[@]} == 1 && -n "${JAMPLE_RUNTIME_DIR:-}" ]]; then echo "$JAMPLE_RUNTIME_DIR"
  elif [[ "$1" == arm64 ]]; then echo "$OUT/runtime"
  else echo "$OUT/runtime-$1"; fi
}
for arch in "${ARCHS[@]}"; do
  runtime="$(runtime_for "$arch")"
  if [[ ! -x "$runtime/bin/jample-server" ]]; then
    echo "build.sh: no $arch server runtime at $runtime; build it with" \
      "$([[ $arch == x86_64 ]] && echo "ARCH=x86_64 ")macapp/build-runtime.sh" >&2
    [[ "$ARCH" == universal ]] && echo "  (or make an app for one architecture: ARCH=arm64 macapp/build.sh)" >&2
    exit 1
  fi
  [[ " $(lipo -archs "$runtime/ruby/bin/ruby") " == *" $arch "* ]] ||
    { echo "build.sh: the runtime at $runtime isn't $arch" >&2; exit 1; }
done

# One Swift build per architecture, joined into a universal binary. (`swift build` with two
# --arch flags needs full Xcode; this works with the Command Line Tools.)
cd "$HERE"
BINS=()
for arch in "${ARCHS[@]}"; do
  swift build -c "$CONFIG" --arch "$arch"
  BINS+=("$(swift build -c "$CONFIG" --arch "$arch" --show-bin-path)/Jample")
done

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create "${BINS[@]}" -output "$APP/Contents/MacOS/Jample"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" Support/Info.plist > "$APP/Contents/Info.plist"
# The runtime can need a newer macOS than the app itself (Homebrew's openssl is built for the Mac
# that bottled it); build-runtime.sh's verify step records it. Finder then explains the refusal
# on an older Mac instead of the server failing to start.
min="$(for arch in "${ARCHS[@]}"; do cat "$(runtime_for "$arch")/MINIMUM_MACOS" 2>/dev/null; done |
       grep -E '^[0-9]' | sort -t. -k1,1n -k2,2n | tail -1 || true)"
if [[ -n "$min" && "$(printf '%s\n' 13.0 "$min" | sort -t. -k1,1n -k2,2n | tail -1)" == "$min" ]]; then
  plutil -replace LSMinimumSystemVersion -string "$min" "$APP/Contents/Info.plist"
fi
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
TRIM+=(--exclude='/MINIMUM_MACOS' --exclude='/ruby/bin/rbs' --exclude='/ruby/bin/typeprof' --exclude='/ruby/bin/rdbg')
# rb-fsevent (via listen, which only development mode loads) ships a prebuilt fsevent_watch built
# against a pre-10.9 SDK with a signature notarization rejects; production never runs it.
TRIM+=(--exclude='/app/vendor/bundle/ruby/*/gems/rb-fsevent-*/bin/fsevent_watch')
for arch in "${ARCHS[@]}"; do
  rsync -a --delete --delete-excluded "${TRIM[@]}" "$(runtime_for "$arch")/" "$APP/Contents/Resources/runtime-$arch/"
done
# The Max for Live device, for File > Install Ableton Device…. The .js must stay next to the .amxd.
mkdir -p "$APP/Contents/Resources/MaxDevice"
cp "$ROOT/m4l/JampleLive.amxd" "$ROOT/m4l/jample_reveal.js" "$APP/Contents/Resources/MaxDevice/"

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
echo "Built $APP ($(lipo -archs "$APP/Contents/MacOS/Jample"), macOS $(plutil -extract LSMinimumSystemVersion raw "$APP/Contents/Info.plist")+)"
[[ "${1:-}" == "--open" ]] && open "$APP"
exit 0
