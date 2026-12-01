#!/usr/bin/env bash
# Builds the native Jample runtime into macapp/build/runtime/: everything the Mac app needs to run
# the Rails server without Docker. The output is gitignored and can be deleted anytime.
#
#   macapp/build-runtime.sh             # build or update macapp/build/runtime
#   FORCE_RUBY=1 macapp/build-runtime.sh   # rebuild Ruby too (ffmpeg and aubio rebuild when
#                                          # their folders under build/src are deleted)
#
# Layout of the result (relocatable: copy the folder anywhere and it still runs):
#   ruby/       Ruby 3.4.7 built from the official tarball (--enable-load-relative)
#   app/        a copy of api/ with gems in app/vendor/bundle (deployment mode, no dev/test
#               groups) and the React UI built into app/public/
#   tools/      ffmpeg (a minimal LGPL build: mp3/flac/wav in, 16-bit wav out, afade/aresample),
#               aubioonset and jample_tempo (api/tools/jample_tempo.c), all built from source
#               and linking only macOS system libraries (plus aubiotrack, which the tests use).
#               The aubio tools are wrappers that
#               decode with that ffmpeg first (see build_tools); the binaries are in libexec/.
#   lib/        openssl and libyaml from Homebrew, which Ruby links, with references rewritten
#               to @loader_path
#   LICENSES/   licence texts for what the runtime ships (see LICENSES/README)
#   bin/jample-server   serves on 127.0.0.1 or imports (see the comments in it); writes only to
#               its state folder, never inside the runtime
#
# Needs: Xcode Command Line Tools, Homebrew with `brew install libyaml openssl@3`, and the dev
# stack's frontend container running (`bin/dc up -d`), which builds the UI. Source tarballs are
# downloaded into macapp/build/src once and checked against the SHA-256 sums below.
#
# Steps can be run on their own, e.g. `macapp/build-runtime.sh tools relocate verify`.
#
# Intel: `ARCH=x86_64 macapp/build-runtime.sh` builds an x86_64 runtime into
# macapp/build/runtime-x86_64/ (build folders under build/src/x86_64). On Apple Silicon the script
# reruns itself under Rosetta, so everything (Ruby, gems' extensions, ffmpeg, aubio) builds as
# x86_64 natively. That needs Rosetta (softwareupdate --install-rosetta --agree-to-license).
# Homebrew no longer installs on Intel, so the Intel runtime builds its own openssl and libyaml
# (the deps step, static, into build/src/x86_64/deps-out) and needs no Homebrew at all.
# Then `ARCH=x86_64 macapp/build.sh` makes the Intel app.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
BUILD="$HERE/build"
SRC="$BUILD/src"

# arm64 (Apple Silicon) or x86_64 (Intel); default this Mac's. The arm64 runtime keeps the
# original folders, so an existing build carries on where it left off.
ARCH="${ARCH:-$(uname -m)}"
case "$ARCH" in
  arm64) RT="${JAMPLE_RUNTIME_DIR:-$BUILD/runtime}"; WORK="$SRC" ;;
  x86_64) RT="${JAMPLE_RUNTIME_DIR:-$BUILD/runtime-x86_64}"; WORK="$SRC/x86_64" ;;
  *) echo "build-runtime: ARCH must be arm64 or x86_64, not $ARCH" >&2; exit 64 ;;
esac
# Under Rosetta, uname -m says x86_64 and every universal tool it starts (cc, make, curl...)
# runs as x86_64 too, so Ruby's configure, mkmf and ffmpeg's configure all see an Intel Mac.
if [[ "$(uname -m)" != "$ARCH" ]]; then
  [[ "$ARCH" == x86_64 ]] || { echo "build-runtime: an arm64 runtime needs an Apple Silicon Mac" >&2; exit 1; }
  arch -x86_64 /usr/bin/true 2>/dev/null ||
    { echo "build-runtime: Rosetta is missing: softwareupdate --install-rosetta --agree-to-license" >&2; exit 1; }
  shell="$BASH"; lipo -archs "$shell" 2>/dev/null | grep -qw x86_64 || shell=/bin/bash
  exec arch -x86_64 "$shell" "$0" "$@"
fi
# Keep Apple Silicon Homebrew out of an Intel build: its pkg-config and libraries are arm64.
if [[ "$ARCH" == x86_64 ]]; then
  PATH="/usr/local/bin:$(tr : '\n' <<<"$PATH" | grep -v '^/opt/homebrew' | paste -sd: -)"
  unset PKG_CONFIG_PATH CPATH LIBRARY_PATH
fi
# The oldest macOS our own builds (Ruby, gem extensions, ffmpeg, aubio) run on. Homebrew's
# openssl and libyaml are built for the Mac that bottled them and can raise it; verify reports
# the real minimum and build.sh writes it into the app's Info.plist.
export MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-13.0}"

RUBY_VERSION=3.4.7
RUBY_SHA256=23815a6d095696f7919090fdc3e2f9459b2c83d57224b2e446ce1f5f7333ef36  # cache.ruby-lang.org/pub/ruby/index.txt
RUBY_URL="https://cache.ruby-lang.org/pub/ruby/${RUBY_VERSION%.*}/ruby-$RUBY_VERSION.tar.gz"
FFMPEG_VERSION=9.1
FFMPEG_SHA256=1a4d394ae63d190a526cd052eb4415c156b5c5e2df37efab41a7de0b8fde2433  # same as Homebrew's formula
FFMPEG_URL="https://ffmpeg.org/releases/ffmpeg-$FFMPEG_VERSION.tar.xz"
AUBIO_VERSION=0.4.9
AUBIO_SHA256=d48282ae4dab83b3dc94c16cf011bcb63835c1c02b515490e1883049c3d1f3da  # same as Homebrew's formula
AUBIO_URL="https://aubio.org/pub/aubio-$AUBIO_VERSION.tar.bz2"
# The Intel runtime's own openssl and libyaml (deps step); the arm64 one uses Homebrew's.
OPENSSL_VERSION=3.5.9
OPENSSL_SHA256=603f5602e2eef00d77fbd429d34dcd5822bb301757a1bc9cdb24c670f1eb859a  # openssl's official .sha256 file
OPENSSL_URL="https://github.com/openssl/openssl/releases/download/openssl-$OPENSSL_VERSION/openssl-$OPENSSL_VERSION.tar.gz"
LIBYAML_VERSION=0.2.5
LIBYAML_SHA256=c642ae9b75fee120b2d96c712538bd2cf283228d2337df2cf2988e3c02678ef4  # same as pyyaml.org's and Homebrew's 0.2.5 formula
LIBYAML_URL="https://github.com/yaml/libyaml/releases/download/$LIBYAML_VERSION/yaml-$LIBYAML_VERSION.tar.gz"

log() { printf '\n==> %s\n' "$*"; }
die() { printf 'build-runtime: %s\n' "$*" >&2; exit 1; }

# Keep the caller's Ruby/Bundler settings (e.g. a sourced dev env) out of the build.
unset GEM_HOME GEM_PATH RUBYOPT RUBYLIB BUNDLE_PATH BUNDLE_APP_CONFIG BUNDLE_GEMFILE \
      BUNDLE_DEPLOYMENT BUNDLE_WITHOUT DATABASE_URL

check_prereqs() {
  command -v cc >/dev/null || die "Xcode Command Line Tools are missing (xcode-select --install)"
  mkdir -p "$WORK"
  DEPS="$WORK/deps-out"
  "$ROOT/bin/dc" ps --status running --services 2>/dev/null | grep -qx frontend ||
    die "the frontend container isn't running; start the dev stack with bin/dc up -d"
  if [[ "$ARCH" == x86_64 ]]; then
    # No Homebrew for Intel: openssl and libyaml come from the deps step. BREW stays /usr/local
    # so relocate and verify still catch anything that links an old Intel Homebrew there.
    BREW=/usr/local
    OPENSSL_DIR="$DEPS" LIBYAML_DIR="$DEPS"
    return
  fi
  local brew_cmd=/opt/homebrew/bin/brew
  [[ -x "$brew_cmd" ]] || brew_cmd="$(command -v brew)" || die "Homebrew is missing"
  BREW="$("$brew_cmd" --prefix)"
  for formula in libyaml openssl@3; do
    "$brew_cmd" list --versions "$formula" >/dev/null || die "$brew_cmd install $formula"
  done
  OPENSSL_DIR="$BREW/opt/openssl@3" LIBYAML_DIR="$BREW/opt/libyaml"
}

# Downloads a source tarball into $SRC once and checks its SHA-256. Prints its path.
fetch() {
  local url="$1" sha="$2" tarball="$SRC/$(basename "$1")"
  mkdir -p "$SRC"
  [[ -f "$tarball" ]] || curl -fsSL -o "$tarball" "$url" || die "download failed: $url"
  echo "$sha  $tarball" | shasum -a 256 -c - >/dev/null || die "checksum mismatch for $tarball"
  echo "$tarball"
}

# The Intel runtime's openssl and libyaml, static, into $DEPS (Ruby links them in). The arm64
# runtime uses Homebrew's, so this is a no-op there.
build_deps() {
  [[ "$ARCH" == x86_64 ]] || return 0
  local tarball
  if [[ -f "$DEPS/lib/libyaml.a" ]]; then
    log "libyaml $LIBYAML_VERSION already built (delete $DEPS to rebuild)"
  else
    log "Building libyaml $LIBYAML_VERSION"
    tarball="$(fetch "$LIBYAML_URL" "$LIBYAML_SHA256")"
    rm -rf "$WORK/yaml-$LIBYAML_VERSION"
    tar -xzf "$tarball" -C "$WORK"
    (
      cd "$WORK/yaml-$LIBYAML_VERSION"
      ./configure --prefix="$DEPS" --disable-shared --enable-static CFLAGS="-O2 -fPIC" \
        > "$WORK/libyaml-configure.log" 2>&1 || die "libyaml configure failed, see $WORK/libyaml-configure.log"
      make -j"$(sysctl -n hw.ncpu)" > "$WORK/libyaml-make.log" 2>&1 || die "libyaml make failed, see $WORK/libyaml-make.log"
      make install > "$WORK/libyaml-install.log" 2>&1 || die "libyaml install failed, see $WORK/libyaml-install.log"
    )
  fi
  if [[ -f "$DEPS/lib/libssl.a" ]]; then
    log "OpenSSL $OPENSSL_VERSION already built (delete $DEPS/lib/libssl.a to rebuild)"
  else
    log "Building OpenSSL $OPENSSL_VERSION"
    tarball="$(fetch "$OPENSSL_URL" "$OPENSSL_SHA256")"
    rm -rf "$WORK/openssl-$OPENSSL_VERSION"
    tar -xzf "$tarball" -C "$WORK"
    (
      cd "$WORK/openssl-$OPENSSL_VERSION"
      # /private/etc/ssl is macOS's own cert.pem, so Ruby's default cert store works.
      ./Configure darwin64-x86_64-cc no-shared no-tests no-docs --prefix="$DEPS" --libdir=lib \
        --openssldir=/private/etc/ssl > "$WORK/openssl-configure.log" 2>&1 ||
        die "OpenSSL configure failed, see $WORK/openssl-configure.log"
      make -j"$(sysctl -n hw.ncpu)" > "$WORK/openssl-make.log" 2>&1 || die "OpenSSL make failed, see $WORK/openssl-make.log"
      make install_sw > "$WORK/openssl-install.log" 2>&1 || die "OpenSSL install failed, see $WORK/openssl-install.log"
    )
  fi
}

build_ruby() {
  if [[ -z "${FORCE_RUBY:-}" && -x "$RT/ruby/bin/ruby" ]] &&
     [[ "$("$RT/ruby/bin/ruby" -e 'print RUBY_VERSION')" == "$RUBY_VERSION" ]]; then
    log "Ruby $RUBY_VERSION already built (FORCE_RUBY=1 rebuilds it)"
    return
  fi
  log "Building Ruby $RUBY_VERSION"
  local tarball
  tarball="$(fetch "$RUBY_URL" "$RUBY_SHA256")"
  rm -rf "$WORK/ruby-$RUBY_VERSION" "$RT/ruby"
  tar -xzf "$tarball" -C "$WORK"
  (
    cd "$WORK/ruby-$RUBY_VERSION"
    # Static libruby and no GMP, so the binary needs only system libraries plus openssl/libyaml
    # (relocated below). The header padding lets relocate rewrite dylib paths in Ruby and in
    # every gem extension built with it (mkmf reuses these LDFLAGS).
    ./configure --prefix="$RT/ruby" --enable-load-relative --disable-install-doc \
      --disable-shared --without-gmp \
      --with-openssl-dir="$OPENSSL_DIR" --with-libyaml-dir="$LIBYAML_DIR" \
      LDFLAGS="-Wl,-headerpad_max_install_names" > "$WORK/ruby-configure.log" 2>&1 ||
      die "Ruby configure failed, see $WORK/ruby-configure.log"
    make -j"$(sysctl -n hw.ncpu)" > "$WORK/ruby-make.log" 2>&1 || die "Ruby make failed, see $WORK/ruby-make.log"
    make install > "$WORK/ruby-install.log" 2>&1 || die "Ruby install failed, see $WORK/ruby-install.log"
  )
}

copy_app() {
  log "Copying api/ to runtime/app"
  mkdir -p "$RT/app"
  # P(rotect) keeps the installed gems and their config across runs.
  rsync -a --delete \
    --filter='P /vendor/bundle/' --filter='P /.bundle/' \
    --exclude='/.env' --exclude='/.env.*' --exclude='/tmp/' --exclude='/log/' --exclude='/storage/' \
    --exclude='/public/slices/' --exclude='/test/' --exclude='/vendor/' --exclude='/.bundle/' \
    --exclude='/node_modules/' --exclude='/tools/jample_tempo' --exclude='/Dockerfile*' \
    --exclude='*.sqlite3*' --exclude='.DS_Store' \
    "$ROOT/api/" "$RT/app/"
  # The sync removes the built UI from public/; put back the last build, if any (see build_ui).
  [[ -d "$SRC/ui" ]] && cp -R "$SRC/ui/." "$RT/app/public/"
  return 0
}

install_gems() {
  log "Installing gems (deployment mode, without development and test)"
  (
    cd "$RT/app"
    export PATH="$RT/ruby/bin:/usr/bin:/bin:/usr/sbin:/sbin:$BREW/bin"
    bundle config set --local deployment true
    bundle config set --local path vendor/bundle
    bundle config set --local without development:test
    bundle install --quiet
    rm -rf vendor/bundle/ruby/*/cache
  )
}

build_ui() {
  log "Building the React UI in the frontend container"
  # Empty API base: the UI calls the server that serves it (see frontend/src/api.js).
  "$ROOT/bin/dc" exec -T -e VITE_JAMPLE_API= frontend \
    npm run build -- --outDir /tmp/jample-runtime-ui --emptyOutDir > "$SRC/ui-build.log" 2>&1 ||
    die "UI build failed, see $SRC/ui-build.log"
  rm -rf "$SRC/ui" && mkdir -p "$SRC/ui"
  "$ROOT/bin/dc" cp frontend:/tmp/jample-runtime-ui/. "$SRC/ui/" > /dev/null
  cp -R "$SRC/ui/." "$RT/app/public/"
}

# Only what Jample asks of ffmpeg: SliceRenderer cuts mp3 (and flac/wav) to 16-bit stereo wav
# with afade, and ffmpeg inserts aresample/aformat for -ac 2. No GPL or nonfree parts, no
# external libraries, so the binary is LGPL 2.1+ and links only system frameworks.
build_ffmpeg() {
  local out="$WORK/ffmpeg-$FFMPEG_VERSION-out"
  if [[ -x "$out/bin/ffmpeg" ]]; then
    log "ffmpeg $FFMPEG_VERSION already built (delete $out to rebuild)"
    return
  fi
  log "Building a minimal ffmpeg $FFMPEG_VERSION"
  local tarball
  tarball="$(fetch "$FFMPEG_URL" "$FFMPEG_SHA256")"
  rm -rf "$WORK/ffmpeg-$FFMPEG_VERSION" "$out"
  tar -xJf "$tarball" -C "$WORK"
  # ffmpeg's x86 assembly needs nasm; without it the plain C code is fast enough for Jample.
  local asm=()
  [[ "$ARCH" == x86_64 ]] && ! command -v nasm >/dev/null && asm=(--disable-x86asm)
  (
    cd "$WORK/ffmpeg-$FFMPEG_VERSION"
    ./configure --prefix="$out" ${asm[@]+"${asm[@]}"}       --disable-everything --disable-autodetect --disable-doc --disable-network       --disable-ffplay --disable-ffprobe --enable-ffmpeg --enable-static --disable-shared       --enable-swresample       --enable-protocol=file,pipe       --enable-demuxer=mp3,wav,flac,aiff --enable-parser=mpegaudio,flac       --enable-decoder=mp3,mp3float,flac,pcm_s16le,pcm_s24le,pcm_f32le       --enable-muxer=wav --enable-encoder=pcm_s16le       --enable-filter=afade,aresample,aformat,anull,atrim,abuffer,abuffersink       > "$WORK/ffmpeg-configure.log" 2>&1 || die "ffmpeg configure failed, see $WORK/ffmpeg-configure.log"
    grep -q "^License: LGPL" "$WORK/ffmpeg-configure.log" || die "ffmpeg isn't configured as LGPL"
    make -j"$(sysctl -n hw.ncpu)" > "$WORK/ffmpeg-make.log" 2>&1 || die "ffmpeg make failed, see $WORK/ffmpeg-make.log"
    make install > "$WORK/ffmpeg-install.log" 2>&1 || die "ffmpeg install failed"
  )
}

# aubio's own build uses an old waf; compiling the sources directly is simpler and pins the
# backends: AudioToolbox to read files (mp3 included), Accelerate for the FFT, as Homebrew's macOS
# build does, but without libsndfile. Produces a static libaubio.a, aubioonset and aubiotrack.
build_aubio() {
  local out="$WORK/aubio-$AUBIO_VERSION-out"
  if [[ -x "$out/bin/aubioonset" && -x "$out/bin/aubiotrack" && -f "$out/lib/libaubio.a" ]]; then
    log "aubio $AUBIO_VERSION already built (delete $out to rebuild)"
    return
  fi
  log "Building aubio $AUBIO_VERSION"
  local tarball src="$WORK/aubio-$AUBIO_VERSION"
  tarball="$(fetch "$AUBIO_URL" "$AUBIO_SHA256")"
  rm -rf "$src" "$out"
  tar -xjf "$tarball" -C "$WORK"
  mkdir -p "$out/obj" "$out/lib" "$out/bin" "$out/include/aubio"
  cat > "$out/config.h" <<'CONFIG'
/* Written by macapp/build-runtime.sh in place of aubio's waf configure. */
#define HAVE_STDLIB_H 1
#define HAVE_STDIO_H 1
#define HAVE_COMPLEX_H 1
#define HAVE_MATH_H 1
#define HAVE_STRING_H 1
#define HAVE_ERRNO_H 1
#define HAVE_LIMITS_H 1
#define HAVE_STDARG_H 1
#define HAVE_GETOPT_H 1
#define HAVE_UNISTD_H 1
#define HAVE_C99_VARARGS_MACROS 1
#define HAVE_SOURCE_APPLE_AUDIO 1
#define HAVE_SINK_APPLE_AUDIO 1
#define HAVE_ACCELERATE 1
#define HAVE_WAVREAD 1
#define HAVE_WAVWRITE 1
#define HAVE_MEMCPY_HACKS 1
#define NDEBUG 1
CONFIG
  local cflags=(-O2 -fPIC -DHAVE_CONFIG_H -DAUBIO_PREFIX='"/"' -DPACKAGE='"aubio"'
                -I"$out" -I"$src/src" -Wno-deprecated-declarations)
  local file obj
  while IFS= read -r -d '' file; do
    obj="$out/obj/$(echo "${file#"$src/src/"}" | tr / _).o"
    cc "${cflags[@]}" -c "$file" -o "$obj" 2>>"$WORK/aubio-cc.log" || die "aubio: $file failed, see $WORK/aubio-cc.log"
  done < <(find "$src/src" -name '*.c' -print0)
  ar rcs "$out/lib/libaubio.a" "$out"/obj/*.o
  (cd "$src/src" && find . -name '*.h' -exec rsync -R {} "$out/include/aubio/" \;)
  cc "${cflags[@]}" -I"$src/examples" -Wl,-headerpad_max_install_names \
    "$src/examples/aubioonset.c" "$src/examples/utils.c" "$src/examples/jackio.c" \
    "$out/lib/libaubio.a" "${AUBIO_FRAMEWORKS[@]}" -lm -o "$out/bin/aubioonset" \
    2>>"$WORK/aubio-cc.log" || die "aubioonset failed, see $WORK/aubio-cc.log"
  # aubiotrack: Jample doesn't run it, but the test suite compares jample_tempo with it.
  cc "${cflags[@]}" -I"$src/examples" -Wl,-headerpad_max_install_names \
    "$src/examples/aubiotrack.c" "$src/examples/utils.c" "$src/examples/jackio.c" \
    "$out/lib/libaubio.a" "${AUBIO_FRAMEWORKS[@]}" -lm -o "$out/bin/aubiotrack" \
    2>>"$WORK/aubio-cc.log" || die "aubiotrack failed, see $WORK/aubio-cc.log"
}
AUBIO_FRAMEWORKS=(-framework CoreFoundation -framework AudioToolbox -framework Accelerate)

# aubio on macOS reads mp3 through CoreAudio, which places the start of some mp3s differently
# from ffmpeg (about 12 ms earlier on a third of a sampled library). Slices are cut by ffmpeg,
# and the Docker images' aubio decodes with libav, so the tools in runtime/tools decode with the
# bundled ffmpeg first and run the real binary (runtime/tools/libexec) on the wav. That matched
# Docker's onsets on 29 of 30 sampled tracks. If ffmpeg can't read a file, aubio reads it itself.
write_decode_wrapper() {
  local name="$1" usage="$2"
  cat > "$RT/tools/$name" <<WRAPPER
#!/bin/bash
# $name with the input decoded by the bundled ffmpeg first (see macapp/build-runtime.sh).
# Usage as the real tool: $usage
set -uo pipefail
here="\$(cd "\$(dirname "\${BASH_SOURCE[0]}")" && pwd)"
args=("\$@")
input=""
WRAPPER
  if [[ "$name" == aubio* ]]; then
    cat >> "$RT/tools/$name" <<'WRAPPER'
for ((i = 0; i < ${#args[@]} - 1; i++)); do
  [[ "${args[i]}" == "-i" ]] && { input="${args[i+1]}"; index=$((i + 1)); }
done
WRAPPER
  else
    cat >> "$RT/tools/$name" <<'WRAPPER'
[[ ${#args[@]} -eq 1 ]] && { input="${args[0]}"; index=0; }
WRAPPER
  fi
  cat >> "$RT/tools/$name" <<WRAPPER
real="\$here/libexec/$name"
[[ -n "\$input" && -f "\$input" ]] || exec "\$real" "\$@"
# A .wav name matters: CoreAudio reads an extensionless wav with a different start offset.
tmp="\$(mktemp -d "\${TMPDIR:-/tmp}/jample-decode.XXXXXX")" || exec "\$real" "\$@"
trap 'rm -rf "\$tmp"' EXIT
wav="\$tmp/input.wav"
if "\$here/ffmpeg" -v error -nostdin -y -i "\$input" -c:a pcm_s16le "\$wav" 2>/dev/null; then
  args[index]="\$wav"
fi
"\$real" "\${args[@]}"
WRAPPER
  chmod +x "$RT/tools/$name"
}

build_tools() {
  log "Installing ffmpeg, aubioonset and jample_tempo into runtime/tools"
  local aubio="$WORK/aubio-$AUBIO_VERSION-out"
  rm -rf "$RT/tools" && mkdir -p "$RT/tools/libexec"
  cp "$WORK/ffmpeg-$FFMPEG_VERSION-out/bin/ffmpeg" "$RT/tools/"
  cp "$aubio/bin/aubioonset" "$aubio/bin/aubiotrack" "$RT/tools/libexec/"
  cc -O2 -Wall -I"$aubio/include" -o "$RT/tools/libexec/jample_tempo" "$ROOT/api/tools/jample_tempo.c" \
    "$aubio/lib/libaubio.a" "${AUBIO_FRAMEWORKS[@]}" -lm
  write_decode_wrapper aubioonset "aubioonset -i PATH [options]"
  write_decode_wrapper aubiotrack "aubiotrack -i PATH [options]"
  write_decode_wrapper jample_tempo "jample_tempo PATH"
}

# Licence texts for what the runtime ships. The gems' licences are in their folders under
# app/vendor/bundle.
install_licenses() {
  log "Copying licences into runtime/LICENSES"
  local dir="$RT/LICENSES"
  rm -rf "$dir" && mkdir -p "$dir"
  cp "$WORK/ruby-$RUBY_VERSION/COPYING" "$dir/ruby-COPYING.txt"
  cp "$WORK/ruby-$RUBY_VERSION/BSDL" "$dir/ruby-BSDL.txt"
  cp "$WORK/ruby-$RUBY_VERSION/LEGAL" "$dir/ruby-LEGAL.txt"
  cp "$WORK/ffmpeg-$FFMPEG_VERSION/COPYING.LGPLv2.1" "$dir/ffmpeg-LGPL-2.1.txt"
  cp "$WORK/aubio-$AUBIO_VERSION/COPYING" "$dir/aubio-GPL-3.txt"
  local ssl_src="OpenSSL 3 from Homebrew (openssl@3)" yaml_src="libyaml from Homebrew"
  if [[ "$ARCH" == x86_64 ]]; then
    cp "$WORK/openssl-$OPENSSL_VERSION/LICENSE.txt" "$dir/openssl-Apache-2.0.txt"
    cp "$WORK/yaml-$LIBYAML_VERSION/License" "$dir/libyaml-MIT.txt"
    ssl_src="OpenSSL $OPENSSL_VERSION, source: $OPENSSL_URL"
    yaml_src="libyaml $LIBYAML_VERSION, source: $LIBYAML_URL"
  else
    cp "$OPENSSL_DIR/LICENSE.txt" "$dir/openssl-Apache-2.0.txt"
    cp "$LIBYAML_DIR/License" "$dir/libyaml-MIT.txt" 2>/dev/null ||
      cp "$WORK/ruby-$RUBY_VERSION/ext/psych/yaml/LICENSE" "$dir/libyaml-MIT.txt" 2>/dev/null || true
  fi
  cat > "$dir/README" <<README
What this runtime ships, and under which licence:

  Ruby $RUBY_VERSION        Ruby licence or BSD-2-Clause    ruby-*.txt
                          source: $RUBY_URL
  ffmpeg $FFMPEG_VERSION         LGPL 2.1 or later (built without GPL or nonfree parts)
                          ffmpeg-LGPL-2.1.txt; source: $FFMPEG_URL
                          configured by macapp/build-runtime.sh (build_ffmpeg)
  aubio $AUBIO_VERSION         GPL 3 or later                  aubio-GPL-3.txt
                          source: $AUBIO_URL
                          tools/libexec/aubioonset, aubiotrack and jample_tempo link it statically;
                          jample_tempo's source is api/tools/jample_tempo.c in the Jample repo
  OpenSSL 3               Apache 2.0                      openssl-Apache-2.0.txt
                          $ssl_src
  libyaml                 MIT                             libyaml-MIT.txt
                          $yaml_src
  Ruby gems               see each gem's folder under app/vendor/bundle/ruby/*/gems
README
}

# install_name_tool, minus its warning that the signature breaks (relocate re-signs).
name_tool() {
  local err
  err="$(install_name_tool "$@" 2>&1)" || { echo "$err" >&2; die "install_name_tool $* failed"; }
  [[ -z "$err" ]] || grep -v "invalidate the code signature" <<<"$err" >&2 || true
}

is_macho() { file -b "$1" | grep -q '^Mach-O'; }

# Non-system libraries a Mach-O file links: anything under the Homebrew prefix.
brew_deps() { otool -L "$1" | tail -n +2 | awk '{print $1}' | grep "^$BREW/" || true; }

# Libraries it loads through @rpath (Homebrew's dylibs load each other this way).
rpath_deps() { otool -L "$1" | tail -n +2 | awk '{print $1}' | sed -n 's|^@rpath/||p'; }

# Libraries an earlier run already pointed at runtime/lib (so a rebuilt lib/ gets them again).
loader_deps() { otool -L "$1" | tail -n +2 | awk '{print $1}' | sed -n 's|^@loader_path/.*lib/||p'; }

# The file's LC_RPATH entries.
rpaths() { otool -l "$1" | awk '/cmd LC_RPATH/{getline; getline; print $2}'; }

# Where Homebrew keeps a library that something loads as @rpath/<name>.
find_brew_lib() {
  local hit
  for hit in "$BREW/lib/$1" "$BREW"/opt/*/lib/"$1"; do
    [[ -f "$hit" ]] && { realpath "$hit"; return; }
  done
  return 1
}

# From a file's folder back up to $RT/lib, e.g. "../../lib" for $RT/ruby/bin/ruby.
lib_from() {
  local dir rel up=""
  dir="$(dirname "$1")"
  [[ "$dir" == "$RT/lib" ]] && { echo "."; return; }
  rel="${dir#"$RT"/}"
  local IFS=/
  for _ in $rel; do up="../$up"; done
  echo "${up}lib"
}

# Copies every Homebrew dylib the runtime links into $RT/lib, points each reference at it through
# @loader_path, and re-signs what changed (arm64 refuses to run a binary with a broken signature).
relocate() {
  log "Relocating Homebrew libraries into runtime/lib"
  rm -rf "$RT/lib" && mkdir -p "$RT/lib"
  local queue=() file dep name changed

  # Copies a Homebrew dylib into $RT/lib (as name, default its own) and queues it for the same pass.
  bring_lib() {
    local target="$RT/lib/${2:-$(basename "$1")}"
    cp "$1" "$target"
    chmod u+w "$target"
    name_tool -id "@rpath/$(basename "$target")" "$target"
    queue+=("$target")
  }
  while IFS= read -r -d '' file; do
    is_macho "$file" && queue+=("$file")
  done < <(find "$RT/ruby" "$RT/app/vendor/bundle" "$RT/tools" -type f \( -perm -u+x -o -name '*.bundle' -o -name '*.dylib' \) -print0)

  while ((${#queue[@]})); do
    file="${queue[0]}"; queue=("${queue[@]:1}")
    changed=""
    for dep in $(brew_deps "$file"); do
      name="$(basename "$dep")"
      [[ -f "$RT/lib/$name" ]] || bring_lib "$(realpath "$dep")" "$name"
      name_tool -change "$dep" "@loader_path/$(lib_from "$file")/$name" "$file"
      changed=1
    done
    # @rpath references stay, but the library must be in $RT/lib and the rpath must point there
    # rather than into Homebrew.
    for name in $(rpath_deps "$file"); do
      [[ "$name" == "$(basename "$file")" ]] && continue
      if [[ ! -f "$RT/lib/$name" ]]; then
        dep="$(find_brew_lib "$name")" || die "$file loads @rpath/$name, which isn't in Homebrew"
        bring_lib "$dep" "$name"
      fi
      if ! rpaths "$file" | grep -qx "@loader_path/$(lib_from "$file")"; then
        name_tool -add_rpath "@loader_path/$(lib_from "$file")" "$file"
        changed=1
      fi
    done
    for name in $(loader_deps "$file"); do
      if [[ ! -f "$RT/lib/$name" ]]; then
        dep="$(find_brew_lib "$name")" || die "$file loads $name, which isn't in Homebrew"
        bring_lib "$dep" "$name"
      fi
    done
    for dep in $(rpaths "$file" | grep -E "^($BREW|/usr/local)/" || true); do
      name_tool -delete_rpath "$dep" "$file"
      changed=1
    done
    if [[ -n "$changed" || "$file" == "$RT/lib/"* ]]; then
      codesign --force --sign - "$file" 2>/dev/null || die "codesign failed for $file"
    fi
  done
}

install_launcher() {
  log "Writing bin/jample-server"
  mkdir -p "$RT/bin"
  cat > "$RT/bin/jample-server" <<'LAUNCHER'
#!/bin/bash
# Runs the Jample server from this runtime folder (built by macapp/build-runtime.sh). Jample.app
# starts it; it also works from a terminal.
#
#   MUSIC_DIR=~/Music/library jample-server          # prepare the database, then serve
#   MUSIC_DIR=~/Music/library jample-server import   # import new tracks from MUSIC_DIR
#   MUSIC_DIR=~/Music/library jample-server prepare  # create or migrate the database only
#
# Rails runs on the Mac, so each folder is the same on both sides (MUSIC_DIR == HOST_MUSIC_DIR,
# and so on). Nothing is written inside this folder, so it can live in a signed, read-only app.
# Settings, all optional except MUSIC_DIR:
#   JAMPLE_STATE_DIR  database, secret key, caches, pid (~/Library/Application Support/Jample)
#   JAMPLE_PORT       default 3000; the server listens on 127.0.0.1 only
#   SLICE_DIR         rendered slices for Max (~/Music/Jample/slices)
#   KEEP_DIR          where "keep" copies slices (~/Music/jample_slices)
set -euo pipefail
RT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
STATE="${JAMPLE_STATE_DIR:-$HOME/Library/Application Support/Jample}"
: "${MUSIC_DIR:?Set MUSIC_DIR to the music folder}"
export SLICE_DIR="${SLICE_DIR:-$HOME/Music/Jample/slices}"
export KEEP_DIR="${KEEP_DIR:-$HOME/Music/jample_slices}"
export HOST_MUSIC_DIR="$MUSIC_DIR" HOST_SLICE_DIR="$SLICE_DIR" HOST_KEEP_DIR="$KEEP_DIR"
export JAMPLE_DB_PATH="${JAMPLE_DB_PATH:-$STATE/jample.sqlite3}"
export JAMPLE_TEMPO_CMD="$RT/tools/jample_tempo"
export PATH="$RT/tools:$RT/ruby/bin:/usr/bin:/bin:/usr/sbin:/sbin"
export RAILS_ENV=production RAILS_SERVE_STATIC_FILES=1 RAILS_LOG_LEVEL="${RAILS_LOG_LEVEL:-info}"
export BUNDLE_GEMFILE="$RT/app/Gemfile" BOOTSNAP_CACHE_DIR="$STATE/cache"
export PORT="${JAMPLE_PORT:-3000}" PIDFILE="$STATE/server.pid"
unset GEM_HOME GEM_PATH BUNDLE_PATH BUNDLE_APP_CONFIG RUBYOPT RUBYLIB DATABASE_URL
mkdir -p "$STATE" "$SLICE_DIR"

# A secret_key_base made once and kept with the database, as the release image does.
secret="$STATE/secret_key_base"
[[ -s "$secret" ]] || (umask 077 && ruby -rsecurerandom -e 'print SecureRandom.hex(64)' > "$secret")
export SECRET_KEY_BASE="$(cat "$secret")"

cd "$RT/app"
case "${1:-serve}" in
  serve)
    bin/rails db:prepare
    # puma directly: `rails server` creates tmp/ in the app folder.
    exec bundle exec puma -C config/puma.rb -b "tcp://127.0.0.1:$PORT"
    ;;
  prepare)
    exec bin/rails db:prepare
    ;;
  import)
    # $stdout.sync so progress lines arrive as they're printed.
    exec bin/rails runner '$stdout.sync = true; Track.import_tracks'
    ;;
  *)
    echo "usage: jample-server [serve|import|prepare]" >&2
    exit 64
    ;;
esac
LAUNCHER
  chmod +x "$RT/bin/jample-server"
}

# The macOS a Mach-O file needs (LC_BUILD_VERSION minos, or LC_VERSION_MIN_MACOSX on old ones).
min_macos() {
  otool -l "$1" | awk '/cmd LC_BUILD_VERSION/ {b=1} b && $1=="minos" {print $2; b=0}
                       /cmd LC_VERSION_MIN_MACOSX/ {v=1} v && $1=="version" {print $2; v=0}'
}

verify() {
  log "Checking the runtime"
  local file leftovers="" wrong_arch="" minos=""
  while IFS= read -r -d '' file; do
    is_macho "$file" || continue
    if { otool -L "$file" | tail -n +2 | awk '{print $1}'; rpaths "$file"; } | grep -qE "^($BREW|/usr/local|/opt/homebrew)/"; then
      leftovers+="  $file"$'\n'
    fi
    lipo -archs "$file" 2>/dev/null | grep -qw "$ARCH" || wrong_arch+="  $file ($(lipo -archs "$file" 2>/dev/null))"$'\n'
    minos+="$(min_macos "$file")"$'\n'
  done < <(find "$RT" -type f \( -perm -u+x -o -name '*.bundle' -o -name '*.dylib' \) -print0)
  [[ -z "$leftovers" ]] || die "these still link Homebrew paths:"$'\n'"$leftovers"
  [[ -z "$wrong_arch" ]] || die "these aren't $ARCH:"$'\n'"$wrong_arch"
  # build.sh puts this in the app's LSMinimumSystemVersion.
  minos="$(grep -E '^[0-9]' <<<"$minos" | sort -t. -k1,1n -k2,2n | tail -1)"
  echo "${minos:-13.0}" > "$RT/MINIMUM_MACOS"
  echo "$ARCH; needs macOS $(cat "$RT/MINIMUM_MACOS") or later"
  "$RT/ruby/bin/ruby" -ropenssl -rpsych -e 'puts "ruby #{RUBY_VERSION}, #{OpenSSL::OPENSSL_VERSION}, libyaml #{Psych::LIBYAML_VERSION}"'
  "$RT/tools/ffmpeg" -hide_banner -version | head -1
  "$RT/tools/aubioonset" -i "$ROOT/api/test/fixtures/files/drum loop 120 bpm.mp3" | head -2 | tr '\n' ' '; echo
  "$RT/tools/jample_tempo" "$ROOT/api/test/fixtures/files/drum loop 120 bpm.mp3" | cut -c1-60
  echo "lib/: $(ls "$RT/lib" | wc -l | tr -d ' ') dylibs; runtime size $(du -sh "$RT" | cut -f1)"
}

STEPS=(deps ruby ffmpeg aubio app gems ui tools licenses relocate launcher verify)
check_prereqs
for step in "${@:-${STEPS[@]}}"; do
  case "$step" in
    deps) build_deps ;;
    ruby) build_ruby ;;
    ffmpeg) build_ffmpeg ;;
    aubio) build_aubio ;;
    app) copy_app ;;
    gems) install_gems ;;
    ui) build_ui ;;
    tools) build_tools ;;
    licenses) install_licenses ;;
    relocate) relocate ;;
    launcher) install_launcher ;;
    verify) verify ;;
    *) die "unknown step $step (steps: ${STEPS[*]})" ;;
  esac
done
log "Built $RT"
