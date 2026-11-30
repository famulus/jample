# Jample.app

A small native Mac app around the release stack (`release/compose.yml`): a regular window with
a Dock icon that shows the Jample web UI in a WebKit view. No menu bar extra.

What it does:

- On launch, finds Docker. If Docker Desktop isn't installed it says so with a download link; if
  it's installed but not running it offers to open it and continues once it's up.
- On first run, asks for the music folder (File > Choose Music Folder…, ⌘O, any time later).
  The choice is written to `JAMPLE_MUSIC_DIR` in the env file, the stack is restarted with it,
  and an import runs. Progress shows under the window title.
- File > Choose Kept Slices Folder… picks where the Keep button saves slices (WAV). It's written
  to `JAMPLE_KEEP_DIR` and the stack restarts so the folder is mounted at `/keep`. The default
  is `~/Music/jample_slices`. File > Show Kept Slices in Finder opens it.
- Runs `docker compose up -d`, shows "Starting Jample…" until the server answers, then the UI.
- File > Import New Music (⌘I) picks up new tracks. Quitting during an import asks first;
  tracks already imported are kept.
- Quitting (or closing the window) runs `docker compose down`. Data stays in the Docker volumes.

## Build

Needs the Xcode Command Line Tools only (no Xcode project):

```bash
macapp/build.sh            # -> macapp/build/Jample.app (Apple Silicon)
macapp/build.sh --open     # build and launch
```

The app bundles a copy of `release/compose.yml`; rebuild after changing it. It needs the
`jample-web` image (`bin/build-release`) until images are published to a registry. When
`JAMPLE_IMAGE` is a registry path (it contains a `/`), the app pulls it on every start: a
download the first time, and an update check, capped at a minute, after that.

## Settings

`~/Library/Application Support/Jample/jample.env`, the same keys as
`release/jample.env.example`, plus `JAMPLE_PROJECT` (compose project name, default `jample`).
File > Show Settings File in Finder opens it. File > Show Server Log saves the last 500 lines of
the server log next to it.

## Dev stack vs. Jample.app

The development stack (`bin/dc`, `compose.yml` at the repo root, project `api`) and Jample.app's
release stack (project `jample`) are separate: each has its own database, so switching between
them loses nothing. But both serve on port 3000, and the Max for Live device only talks to
port 3000, so only one can have it at a time. If the other one is running, the app shows
"Port 3000 is already in use".

Taking turns (the Max device follows whichever is running):

```bash
bin/dc stop       # then open Jample.app
```

Quit Jample.app (that stops its stack), then `bin/dc up -d` to go back to dev.

Running both at once: add `JAMPLE_PORT=3001` to the app's settings file (File > Show Settings
File in Finder) and click Try Again. Dev keeps 3000 and the Max device; the app's UI works on
3001 but Max won't reach it.

The app's database starts empty; its import (⌘I, or automatic after choosing a folder) reads
the whole music folder at about half a second per track.

## Testing beside the development stack

To test a build without touching your real app settings, give it its own settings folder, port
and project:

```bash
mkdir -p /tmp/jample-app-test
printf 'JAMPLE_PORT=3001\nJAMPLE_PROJECT=jample-macapp-test\n' > /tmp/jample-app-test/jample.env
JAMPLE_APP_DIR=/tmp/jample-app-test macapp/build/Jample.app/Contents/MacOS/Jample
```

A debug build (`CONFIG=debug macapp/build.sh`) adds signal hooks for scripted checks, see
`Sources/Jample/DebugHooks.swift`. Release builds don't include them.

## Signing and distribution

The build is ad-hoc signed only, which is enough to run it on the Mac that built it. Copied to
another Mac it will be blocked by Gatekeeper (right-click > Open, or
`xattr -dr com.apple.quarantine Jample.app`). Distributing it properly needs an Apple Developer
account ($99/year): sign with a Developer ID Application certificate using the hardened runtime,
then notarize with `xcrun notarytool` and staple the ticket. None of that is set up here.
