#!/usr/bin/env bash
# Builds the native Jample runtime into macapp/build/runtime/: everything the Mac app needs to run
# the Rails server without Docker. The output is gitignored and can be deleted anytime.
#
#   macapp/build-runtime.sh             # build or update macapp/build/runtime
#   FORCE_RUBY=1 macapp/build-runtime.sh   # rebuild Ruby too
#
# Layout of the result (relocatable: copy the folder anywhere and it still runs):
#   ruby/       Ruby 3.4.7 built from the official tarball (--enable-load-relative)
#   app/        a copy of api/ with gems in app/vendor/bundle (deployment mode, no dev/test
#               groups) and the React UI built into app/public/
#   tools/      ffmpeg, aubioonset, jample_tempo (Track.tempo_command; api/tools/jample_tempo.c)
#   lib/        the non-system dylibs the above link, with references rewritten to @loader_path
#   bin/jample-server   starts puma on 127.0.0.1 (see the comments in it)
#
# Needs: Xcode Command Line Tools, Homebrew with `brew install aubio ffmpeg libyaml openssl@3
# pkg-config`, and the dev stack's frontend container running (`bin/dc up -d`), which builds the UI.
#
# TODO: ffmpeg and aubioonset are Homebrew's binaries, copied with their dylibs. Homebrew's
# ffmpeg is a GPL build linking ~75 libraries; a release should build a minimal LGPL ffmpeg (mp3
# decoder, pcm wav encoder, afade, aresample, file protocol) and aubio from source instead.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
BUILD="$HERE/build"
RT="${JAMPLE_RUNTIME_DIR:-$BUILD/runtime}"
SRC="$BUILD/src"

RUBY_VERSION=3.4.7
RUBY_SHA256=23815a6d095696f7919090fdc3e2f9459b2c83d57224b2e446ce1f5f7333ef36  # cache.ruby-lang.org/pub/ruby/index.txt
RUBY_URL="https://cache.ruby-lang.org/pub/ruby/${RUBY_VERSION%.*}/ruby-$RUBY_VERSION.tar.gz"

log() { printf '\n==> %s\n' "$*"; }
die() { printf 'build-runtime: %s\n' "$*" >&2; exit 1; }

# Keep the caller's Ruby/Bundler settings (e.g. a sourced dev env) out of the build.
unset GEM_HOME GEM_PATH RUBYOPT RUBYLIB BUNDLE_PATH BUNDLE_APP_CONFIG BUNDLE_GEMFILE \
      BUNDLE_DEPLOYMENT BUNDLE_WITHOUT DATABASE_URL

check_prereqs() {
  command -v cc >/dev/null || die "Xcode Command Line Tools are missing (xcode-select --install)"
  command -v brew >/dev/null || die "Homebrew is missing"
  BREW="$(brew --prefix)"
  for formula in aubio ffmpeg libyaml openssl@3 pkgconf; do
    brew list --versions "$formula" >/dev/null || die "brew install $formula"
  done
  "$ROOT/bin/dc" ps --status running --services 2>/dev/null | grep -qx frontend ||
    die "the frontend container isn't running; start the dev stack with bin/dc up -d"
}

build_ruby() {
  if [[ -z "${FORCE_RUBY:-}" && -x "$RT/ruby/bin/ruby" ]] &&
     [[ "$("$RT/ruby/bin/ruby" -e 'print RUBY_VERSION')" == "$RUBY_VERSION" ]]; then
    log "Ruby $RUBY_VERSION already built (FORCE_RUBY=1 rebuilds it)"
    return
  fi
  log "Building Ruby $RUBY_VERSION"
  mkdir -p "$SRC"
  local tarball="$SRC/ruby-$RUBY_VERSION.tar.gz"
  [[ -f "$tarball" ]] || curl -fsSL -o "$tarball" "$RUBY_URL"
  echo "$RUBY_SHA256  $tarball" | shasum -a 256 -c - >/dev/null || die "checksum mismatch for $tarball"
  rm -rf "$SRC/ruby-$RUBY_VERSION" "$RT/ruby"
  tar -xzf "$tarball" -C "$SRC"
  (
    cd "$SRC/ruby-$RUBY_VERSION"
    # Static libruby and no GMP, so the binary needs only system libraries plus openssl/libyaml
    # (relocated below). The header padding lets relocate rewrite dylib paths in Ruby and in
    # every gem extension built with it (mkmf reuses these LDFLAGS).
    ./configure --prefix="$RT/ruby" --enable-load-relative --disable-install-doc \
      --disable-shared --without-gmp \
      --with-openssl-dir="$BREW/opt/openssl@3" --with-libyaml-dir="$BREW/opt/libyaml" \
      LDFLAGS="-Wl,-headerpad_max_install_names" > "$SRC/ruby-configure.log" 2>&1 ||
      die "Ruby configure failed, see $SRC/ruby-configure.log"
    make -j"$(sysctl -n hw.ncpu)" > "$SRC/ruby-make.log" 2>&1 || die "Ruby make failed, see $SRC/ruby-make.log"
    make install > "$SRC/ruby-install.log" 2>&1 || die "Ruby install failed, see $SRC/ruby-install.log"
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
  mkdir -p "$RT/app/tmp" "$RT/app/log" "$RT/app/storage"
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

build_tools() {
  log "Building jample_tempo and copying ffmpeg and aubioonset"
  rm -rf "$RT/tools" && mkdir -p "$RT/tools"
  cc -O2 -Wall -Wl,-headerpad_max_install_names $(pkg-config --cflags aubio) \
    -o "$RT/tools/jample_tempo" "$ROOT/api/tools/jample_tempo.c" $(pkg-config --libs aubio) -lm
  # TODO (see the header): Homebrew builds for now.
  cp "$(realpath "$BREW/bin/ffmpeg")" "$RT/tools/ffmpeg"
  cp "$(realpath "$BREW/bin/aubioonset")" "$RT/tools/aubioonset"
  chmod u+w "$RT/tools/"*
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
# Starts the Jample server from this runtime folder (built by macapp/build-runtime.sh).
#
#   MUSIC_DIR=~/Music/library jample-server [extra rails server options]
#
# Rails runs on the Mac, so each folder is the same on both sides (MUSIC_DIR == HOST_MUSIC_DIR,
# and so on). Settings, all optional except MUSIC_DIR:
#   JAMPLE_STATE_DIR  database, secret key, caches, pid (~/Library/Application Support/Jample)
#   JAMPLE_PORT       default 3000; the server listens on 127.0.0.1 only
#   SLICE_DIR         rendered slices for Max ($JAMPLE_STATE_DIR/slices)
#   KEEP_DIR          where "keep" copies slices (~/Music/jample_slices)
set -euo pipefail
RT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
STATE="${JAMPLE_STATE_DIR:-$HOME/Library/Application Support/Jample}"
: "${MUSIC_DIR:?Set MUSIC_DIR to the music folder}"
export SLICE_DIR="${SLICE_DIR:-$STATE/slices}"
export KEEP_DIR="${KEEP_DIR:-$HOME/Music/jample_slices}"
export HOST_MUSIC_DIR="$MUSIC_DIR" HOST_SLICE_DIR="$SLICE_DIR" HOST_KEEP_DIR="$KEEP_DIR"
export JAMPLE_DB_PATH="${JAMPLE_DB_PATH:-$STATE/jample.sqlite3}"
export JAMPLE_TEMPO_CMD="$RT/tools/jample_tempo"
export PATH="$RT/tools:$RT/ruby/bin:/usr/bin:/bin:/usr/sbin:/sbin"
export RAILS_ENV=production RAILS_SERVE_STATIC_FILES=1 RAILS_LOG_LEVEL="${RAILS_LOG_LEVEL:-info}"
export BUNDLE_GEMFILE="$RT/app/Gemfile" BOOTSNAP_CACHE_DIR="$STATE/cache"
unset GEM_HOME GEM_PATH BUNDLE_PATH BUNDLE_APP_CONFIG RUBYOPT RUBYLIB DATABASE_URL
mkdir -p "$STATE" "$SLICE_DIR"

# A secret_key_base made once and kept with the database, as the release image does.
secret="$STATE/secret_key_base"
[[ -s "$secret" ]] || (umask 077 && ruby -rsecurerandom -e 'print SecureRandom.hex(64)' > "$secret")
export SECRET_KEY_BASE="$(cat "$secret")"

cd "$RT/app"
bin/rails db:prepare
exec bin/rails server -b 127.0.0.1 -p "${JAMPLE_PORT:-3000}" -P "$STATE/server.pid" "$@"
LAUNCHER
  chmod +x "$RT/bin/jample-server"
}

verify() {
  log "Checking the runtime"
  local file leftovers=""
  while IFS= read -r -d '' file; do
    is_macho "$file" || continue
    if { otool -L "$file" | tail -n +2 | awk '{print $1}'; rpaths "$file"; } | grep -qE "^($BREW|/usr/local)/"; then
      leftovers+="  $file"$'\n'
    fi
  done < <(find "$RT" -type f \( -perm -u+x -o -name '*.bundle' -o -name '*.dylib' \) -print0)
  [[ -z "$leftovers" ]] || die "these still link Homebrew paths:"$'\n'"$leftovers"
  "$RT/ruby/bin/ruby" -ropenssl -rpsych -e 'puts "ruby #{RUBY_VERSION}, #{OpenSSL::OPENSSL_VERSION}, libyaml #{Psych::LIBYAML_VERSION}"'
  "$RT/tools/ffmpeg" -hide_banner -version | head -1
  "$RT/tools/jample_tempo" "$ROOT/api/test/fixtures/files/drum loop 120 bpm.mp3" | cut -c1-60
  echo "lib/: $(ls "$RT/lib" | wc -l | tr -d ' ') dylibs; runtime size $(du -sh "$RT" | cut -f1)"
}

check_prereqs
build_ruby
copy_app
install_gems
build_ui
build_tools
relocate
install_launcher
verify
log "Built $RT"
