# Jample.app

A small native Mac app that runs Jample: a regular window with a Dock icon that shows the Jample
web UI in a WebKit view. No menu bar extra, and no Docker: the app bundles its own server
runtime (Ruby, the Rails app, ffmpeg and aubio) and runs it on 127.0.0.1. It runs on macOS 15
(Sequoia) or later, on Apple Silicon and Intel Macs (see "Apple Silicon and Intel" below for why 15).

What it does:

- On first run, asks for the music folder (File > Choose Music Folder…, ⌘O, any time later).
  The choice is written to `JAMPLE_MUSIC_DIR` in the settings file, the server is restarted
  with it, and an import runs. Progress shows under the window title.
- File > Choose Kept Slices Folder… picks where the Keep button saves slices (WAV). It's written
  to `JAMPLE_KEEP_DIR` and the server restarts. The default is `~/Music/jample_slices`.
  File > Show Kept Slices in Finder opens it.
- Starts the server (`runtime-arm64/bin/jample-server` or `runtime-x86_64/…` inside the app), shows "Starting Jample…" until
  it answers, then the UI. If the port is already taken (the dev stack, another copy) it says so
  before starting anything. If the server stops on its own, the window shows the end of its log.
- File > Install Ableton Device… copies the bundled JampleLive.amxd and its jample_reveal.js
  (they must stay together) into Live's User Library, `Presets/Instruments/Max Instrument`, or
  into a folder you pick if there's no User Library, then shows them in Finder. A different
  version already there is replaced only after asking. If the folder still has the device under
  its old name, JampleThin.amxd, it then asks whether to move that to the Trash ("Keep It" is
  the default, since Live sets saved with JampleThin load it from that file).
- File > Import New Music (⌘I) picks up new tracks. Quitting during an import asks first;
  tracks already imported are kept.
- Quitting (or closing the window) stops the server: SIGTERM, then SIGKILL after 5 seconds. If
  the app crashed or was force-quit and left a server running, the next start finds it through
  `server.pid` and stops it.

## Build

Needs the Xcode Command Line Tools, Homebrew's `libyaml` and `openssl@3` (the Intel runtime
needs Rosetta instead and builds its own; see below), and the dev stack
running (the UI is built in its frontend container):

```bash
macapp/build-runtime.sh    # -> macapp/build/runtime (the first run takes a few minutes)
ARCH=x86_64 macapp/build-runtime.sh   # -> macapp/build/runtime-x86_64, the Intel one
macapp/build.sh            # -> macapp/build/Jample.app, universal (see below; ARCH=arm64 for Apple Silicon only)
macapp/build.sh --open     # build and launch
```

`build-runtime.sh` builds everything the server needs into `macapp/build/runtime/` (gitignored):

| Folder | What |
|---|---|
| `ruby/` | Ruby 3.4.7 from the official tarball, relocatable |
| `app/` | a copy of `api/`, gems vendored without the dev/test groups, the React UI in `public/` |
| `tools/` | a minimal LGPL ffmpeg and aubio (aubioonset, aubiotrack, jample_tempo), built from source |
| `lib/` | Homebrew's openssl and libyaml, which Ruby links, rewritten to load from here (empty in the Intel runtime, which links its own statically) |
| `LICENSES/` | licence texts for what ships, and a README listing the components |
| `bin/jample-server` | `jample-server` serves, `jample-server import` imports |

`build.sh` copies the runtime into the app without what's only needed to build it (Ruby's
headers and static library, caches, gems' test and doc folders, gems Jample never loads), and
copies `m4l/JampleLive.amxd` and `m4l/jample_reveal.js` into `Contents/Resources/MaxDevice`.
The universal app is about 234 MB (about 115 MB per architecture).

Sources are downloaded once into `macapp/build/src` and checked against SHA-256 sums in the
script. The runtime can be copied anywhere and writes nothing inside itself, so it works from a
signed, read-only app. Steps can be rerun on their own, e.g. `macapp/build-runtime.sh app ui`
after changing the Rails app or the UI; then rebuild the app.

### Apple Silicon and Intel (universal app)

`build.sh` makes a universal app by default: a universal `Jample` binary and both runtimes,
`Contents/Resources/runtime-arm64` and `runtime-x86_64`, each about the size of the old single
one. The app starts the runtime for the slice that's running. A runtime can't be merged into one
universal folder, because gems install into per-platform folders (nokogiri, sqlite3 and ffi are
precompiled per platform), so the two sit side by side. `ARCH=arm64 macapp/build.sh` makes an
Apple Silicon-only app, quicker for development and without the Intel runtime.

The Intel runtime is built on an Apple Silicon Mac with `ARCH=x86_64`: `build-runtime.sh` reruns
itself under Rosetta, so Ruby, the gems, ffmpeg and aubio build as x86_64 natively. Homebrew no
longer installs on Intel, so it needs no Homebrew: its first step, `deps`, builds OpenSSL (3.5 LTS)
and libyaml from source as static libraries into `build/src/x86_64/deps-out`, and Ruby links them
in. OpenSSL's certificate folder is macOS's own `/private/etc/ssl`. It only needs Rosetta, once:

```bash
softwareupdate --install-rosetta --agree-to-license
```

Then:

```bash
macapp/build-runtime.sh               # -> macapp/build/runtime (arm64)
ARCH=x86_64 macapp/build-runtime.sh   # -> macapp/build/runtime-x86_64 (build files in build/src/x86_64)
macapp/build.sh                       # -> macapp/build/Jample.app, universal
```

`api/Gemfile.lock` lists the `x86_64-darwin` platform, so the precompiled gems install for Intel.
ffmpeg is built without its x86 assembly unless `nasm` is installed.

The scripts build Ruby, ffmpeg and aubio (and the Intel openssl and libyaml) for macOS 13 and
later (`MACOSX_DEPLOYMENT_TARGET`), but the arm64 runtime's Homebrew openssl and libyaml are built
for the macOS of the Mac that bottled them, which can require a newer one (macOS 15 for the
current bottles). `build-runtime.sh`'s verify step checks every Mach-O is the right
architecture, records the newest macOS any of them needs in `runtime*/MINIMUM_MACOS`, and
`build.sh` sets the app's `LSMinimumSystemVersion` to the newest of the runtimes it bundles.

The aubio tools in `tools/` decode audio with the bundled ffmpeg before analysing it, because
macOS's own mp3 decoder (which aubio would otherwise use) places the start of some mp3s about
12 ms differently from ffmpeg, and ffmpeg is what cuts the slices.

## Settings and state

Everything lives in `~/Library/Application Support/Jample/` (or `$JAMPLE_APP_DIR`):

| File | What |
|---|---|
| `jample.env` | settings: `JAMPLE_MUSIC_DIR`, `JAMPLE_KEEP_DIR`, `JAMPLE_SLICES_DIR` (default `~/Music/Jample/slices`), `JAMPLE_PORT` (default 3000) |
| `jample.sqlite3` | the library database |
| `secret_key_base` | made on first start |
| `server.log`, `server.previous.log` | the server's output, this run and the last |
| `import.log` | the output of an import that failed |
| `server.pid`, `cache/` | while running |

File > Show Settings File in Finder opens the folder; File > Show Server Log opens `server.log`.
The database starts empty; the import (⌘I, or automatic after choosing a folder) reads the whole
music folder at about half a second per track.

To start from the dev stack's library instead (every track, onset, tempo and soft delete):
quit Jample.app, then

```bash
macapp/copy-dev-library.sh --to /path/to/music --set-music-dir
```

It reads `~/jample-data/development.sqlite3` without changing it, rewrites the container paths
(`/host_music/...`) to the Mac folder, moves any database the app already has aside rather than
deleting it, runs migrations with the app's runtime (`jample-server prepare`) and checks the
counts and a sample of paths. `--help` lists the options; `JAMPLE_APP_DIR` points it at a test
folder.

## Dev stack vs. Jample.app

The development stack (`bin/dc`) and Jample.app are separate: each has its own database. But
both serve on port 3000, and the Max for Live device only talks to port 3000, so only one can
have it at a time. If the dev stack is running, the app shows "Port 3000 is already in use".

Taking turns (the Max device follows whichever is running):

```bash
bin/dc stop       # then open Jample.app
```

Quit Jample.app (that stops its server), then `bin/dc up -d` to go back to dev.

Running both at once: add `JAMPLE_PORT=3001` to the app's settings file and click Try Again.
Dev keeps 3000 and the Max device; the app's UI works on 3001 but Max won't reach it.

## Testing beside the development stack

To test a build without touching your real app settings, give it its own folder and port:

```bash
mkdir -p /tmp/jample-app-test
printf 'JAMPLE_PORT=3001\n' > /tmp/jample-app-test/jample.env
JAMPLE_APP_DIR=/tmp/jample-app-test macapp/build/Jample.app/Contents/MacOS/Jample
```

`JAMPLE_RUNTIME_DIR` points the app (and `build.sh`) at another runtime folder. A debug build
(`CONFIG=debug macapp/build.sh`) adds signal hooks for scripted checks: a window screenshot,
setting the music folder, and quitting; see `Sources/Jample/DebugHooks.swift`. Release builds
don't include them.

## Signing and distribution

The build is ad-hoc signed only, which is enough to run it on the Mac that built it. Copied to
another Mac it will be blocked by Gatekeeper (right-click > Open, or
`xattr -dr com.apple.quarantine Jample.app`).

Shipping it as a download (Phase 5 of the native-app plan) needs:

- **An Apple Developer Program membership** ($99/year) and a **Developer ID Application**
  certificate in the login keychain (`security find-identity -v -p codesigning`).
- **Notary credentials**, saved once:
  `xcrun notarytool store-credentials jample-notary --apple-id <id> --team-id <TEAMID>` with an
  app-specific password.
- **Signing inside out with the hardened runtime**: each of the Mach-O files in
  `Contents/Resources/runtime-arm64` and `runtime-x86_64`, about 240 per runtime (Ruby, its
  extensions and gems' `.bundle`s, openssl/libyaml, ffmpeg and the aubio tools), gets `codesign --options runtime --timestamp`, then the app. The
  shell scripts in the runtime are sealed as resources by the app's signature.
- **Entitlements: none expected** (`Support/Jample.entitlements` is empty). The bundled Ruby has
  no JIT (built without YJIT), so no `allow-jit`; ffi and fiddle aren't loaded in production, so
  no `allow-unsigned-executable-memory`; and everything is signed with one Team ID, so library
  validation passes without `disable-library-validation`. If a signed build fails to start, the
  server log (File > Show Server Log) or Console will name the library or exception.
- **A DMG** (the app plus an Applications link), signed, submitted with `xcrun notarytool submit
  --wait`, then stapled (`xcrun stapler staple`) so it opens offline.

`macapp/sign-and-notarize.sh IDENTITY NOTARY_PROFILE` does those steps; without both arguments it
only prints its help. IDENTITY can be the certificate's name or its SHA-1. Before submitting it
checks that every Mach-O carries that Developer ID, the hardened runtime and a timestamp, and
stops on any built against an SDK older than 10.9, which notarization rejects and re-signing can't
fix. (rb-fsevent's prebuilt `fsevent_watch` was one; `build.sh` leaves it out, as only
development mode uses `listen`.) It retries stapling, since the ticket can take a minute to
appear after "Accepted". First notarized on 2026-11-29. Build a release app first
(`macapp/build.sh`, not `CONFIG=debug`).

Signing modifies the files in place and invalidates nothing the app relies on: the runtime is
read-only at run time and finds everything relative to itself.
