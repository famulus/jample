# Jample.app

A small native Mac app around the release stack (`release/compose.yml`): a regular window with
a Dock icon that shows the Jample web UI in a WebKit view. No menu bar extra.

What it does:

- On launch, finds Docker. If Docker Desktop isn't installed it says so with a download link; if
  it's installed but not running it offers to open it and continues once it's up.
- On first run, asks for the music folder (File > Choose Music Folder…, ⌘O, any time later).
  The choice is written to `JAMPLE_MUSIC_DIR` in the env file, the stack is restarted with it,
  and an import runs. Progress shows under the window title.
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
`jample-web` image (`bin/build-release`) until images are published to a registry.

## Settings

`~/Library/Application Support/Jample/jample.env`, the same keys as
`release/jample.env.example`, plus `JAMPLE_PROJECT` (compose project name, default `jample`).
File > Show Settings File in Finder opens it. File > Show Server Log saves the last 500 lines of
the server log next to it.

## Testing beside the development stack

The dev stack holds port 3000, so give a test copy its own settings folder, port and project:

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
