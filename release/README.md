# Running Jample from release images (developers only)

> Musicians: install **Jample.app** instead (see "Installing Jample" in the main README). It
> runs the same server without Docker. This Docker release predates the app and is kept for
> developers, e.g. to test a production build in a container.

This folder runs one container from a prebuilt image: the Jample server (Rails API plus the web
UI), which keeps its database in a single SQLite file. No source code, Ruby, Node or build step.

## Requirements

- An Apple Silicon Mac with Docker Desktop running.
- Ableton Live with Max for Live, and the JampleLive device from `m4l/`.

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

4. Open http://localhost:3000 for the web UI, or load the JampleLive device in Live and press Rnd.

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
- The database (`production.sqlite3`) and the server's secret live in the Docker volume
  `jample_state`. `down` keeps it; `down -v` deletes it and your whole import. To back it up:
  `docker run --rm -v jample_state:/v:ro -v "$PWD":/out alpine tar czf /out/jample_state.tgz -C /v .`

## Updating

```bash
docker compose --env-file jample.env pull     # fetches the newest published image
docker compose --env-file jample.env up -d
```

The server applies any database changes when it starts.

### Coming from a version that used Postgres

Versions before the move to SQLite kept the database in a Postgres container, with its data in
the `jample_db` volume. The new version starts with an empty SQLite database and leaves
`jample_db` alone. To carry your library over (run these with Jample stopped, from the repo
root; the export is only read, and Postgres is never changed):

```bash
# 1. Export the old database (starts a throwaway Postgres on the jample_db volume)
docker run -d --rm --name jample-release-db -e POSTGRES_PASSWORD=unused \
  -v jample_db:/var/lib/postgresql/data postgres:16-alpine
bin/pg-export jample-release-db ~/jample-export jample jample
docker stop jample-release-db

# 2. Load it into the SQLite file in jample_state
docker run --rm -v jample_state:/app/storage -v ~/jample-export:/export:ro jample-web:latest \
  bash -c 'bin/rails db:prepare && bin/rails db:import_postgres_export DIR=/export'
```

The import checks every table against the export and stops if anything differs. Once Jample
works with your library, `docker volume rm jample_db` frees the old database's space.

## For developers: building the image

From the repo root:

```bash
bin/build-release            # builds jample-web:latest and jample-web:<git commit>
```

The image is built from `api/Dockerfile.release` (Rails in production mode, the React UI built
into `public/`, only ffmpeg and aubio as system tools). `api/Dockerfile.release.dockerignore`
keeps `api/.env` and local data out of it. Publishing to `ghcr.io/famulus/jample-web` is
described under "Publish to a registry" in the main README.

To try it next to the development stack, which already uses port 3000, set `JAMPLE_PORT=3001`
and a different project name: `docker compose -p jample-try --env-file jample.env up -d`. The
device only talks to port 3000, so test it with curl, e.g.
`curl localhost:3001/m4l/random/1`.
