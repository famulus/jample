# Running Jample from release images

This folder is all a musician needs: no source code, Ruby, Node or build step. It runs two
containers from prebuilt images, Postgres and the Jample server (Rails API plus the web UI).

## Requirements

- An Apple Silicon Mac with Docker Desktop running.
- Ableton Live with Max for Live, and the JampleThin device from `maxJample/`.

## First run

1. Copy `jample.env.example` to `jample.env` and set `JAMPLE_MUSIC_DIR` to your music folder.
2. Start Jample:

   ```bash
   docker compose --env-file jample.env up -d
   ```

3. Import your library. This reads every track and finds its onsets, at about half a second per
   track, so a large library takes a while. You can play as soon as some tracks are in.

   ```bash
   docker compose --env-file jample.env exec web bin/rails import_tracks
   ```

4. Open http://localhost:3000 for the web UI, or load the JampleThin device in Live and press Rnd.

## Everyday use

| To | Run |
| --- | --- |
| Start | `docker compose --env-file jample.env up -d` |
| Stop (your data is kept) | `docker compose --env-file jample.env down` |
| Check it's running | `docker compose --env-file jample.env ps` |
| See the server log | `docker compose --env-file jample.env logs --tail 50 web` |
| Pick up new music | the import command above (it skips tracks it already has) |

The containers restart on their own when Docker Desktop starts, until you stop them with `down`.

## Searching by tempo

Type `~120BPM` in the search box (any case, `~120 bpm` works too) to list tracks near 120 BPM.
Add other words to narrow it down, e.g. `funk ~120bpm`. The match allows 2% either way
(117.6 to 122.4 BPM); set `JAMPLE_BPM_VARIANCE` in `jample.env` to change the percentage, then
run `up -d` again. Tracks with no clear beat have no BPM and never match.

## Where things are

- Your music folder is mounted read-only. Jample never changes it.
- Slices rendered for the device go to `~/Music/Jample/slices` (`JAMPLE_SLICES_DIR`).
- Slices you Keep go to `~/Music/jample_slices` (`JAMPLE_KEEP_DIR`).
- The database and the server's secret live in Docker volumes named `jample_db` and
  `jample_state`. `down` keeps them; `down -v` deletes them and your whole import.

## Updating

```bash
docker compose --env-file jample.env pull     # once images are published to a registry
docker compose --env-file jample.env up -d
```

The server applies any database changes when it starts.

## For developers: building the image

From the repo root:

```bash
bin/build-release            # builds jample-web:latest and jample-web:<git commit>
```

The image is built from `api/Dockerfile.release` (Rails in production mode, the React UI built
into `public/`, only ffmpeg and aubio as system tools). `api/Dockerfile.release.dockerignore`
keeps `api/.env` and local data out of it. To publish, set `JAMPLE_IMAGE` to a registry path and
add `--push` (see the comments in `bin/build-release`), then set the same `JAMPLE_IMAGE` in
`jample.env`.

To try it next to the development stack, which already uses port 3000, set `JAMPLE_PORT=3001`
and a different project name: `docker compose -p jample-try --env-file jample.env up -d`. The
device only talks to port 3000, so test it with curl, e.g.
`curl localhost:3001/m4l/random/1`.
