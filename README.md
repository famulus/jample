# Jample

Jample is a sampler instrument that turns your whole music library into playable material.
Point it at a folder of songs and it imports every track, finds the onsets (the attacks of
notes and drum hits) and tempo in BPM.
From there, you play it from Ableton Live: the JampleLive Max for Live device asks Jample
for a random slice of a random song, cut cleanly at an onsets.

It's built for digging and happy accidents rather than careful sample prep:

- **Rnd** pulls a new random slice. Back and forward step through the slices you've heard.
- Earlier, later, grow, shrink and nudge move or resize the slice within the song, onset by
  onset, until it sits right.
- **Keep** saves the slice you like as a WAV (in `~/Music/jample_slices` by default) and shows
  it in Finder, ready to drop into a track.
- The web UI (http://localhost:3000, also inside Jample.app) lets you browse and search your
  library, including by tempo, e.g. `funk ~120bpm`.

Your music folder is only ever read, never changed.

## Installing Jample (musicians)

You need a Mac running macOS 15 (Sequoia) or later, Apple Silicon or Intel, and Ableton Live with
Max for Live. Nothing else: no Docker, no terminal.

1. Download **Jample.app** and drag it to your Applications folder.
2. Open it. On first run it asks for your music folder, then imports it: it reads every track
   once to find its onsets and tempo, at about half a second per track. You can play as soon as
   some tracks are in, and File > Import New Music picks up tracks you add later.
3. Choose **File > Install Ableton Device…**. It puts JampleLive into Live's User Library
   (Presets > Instruments > Max Instrument). The device used to be called JampleThin; if the old
   JampleThin is in that folder, Jample offers to move it to the Trash. Keep it until Live sets
   that use it have JampleLive in its place, because Live loads it from that file.
4. In Live, drag JampleLive from the browser onto a MIDI track and press **Rnd**.

Jample.app has to be open while you play: it runs the Jample server the device talks to.
Quitting it stops the server; your library and settings are kept. More in `macapp/README.md`.

> Downloads aren't signed and notarized yet, so for now Jample.app has to be built from this
> repository (`macapp/README.md`) and opened with right-click > Open the first time.

The Docker release in `release/` is an older way to run Jample and is now for developers only.

Everything else in this README is about developing Jample.

---

## Development

Everything runs in Docker; nothing is installed on the Mac except Docker Desktop.

| Service | What | Port |
|---|---|---|
| `web` | Rails 8.1 API (Ruby 3.4.7), source bind-mounted from `api/` | `3000` |
| `frontend` | React 18 + Vite UI, from `frontend/` | `5173` |
| `db` | PostgreSQL 16 | (internal) |

`compose.yml` at the repo root defines the stack (project name `api`). Use `bin/dc`, which runs
`docker compose --env-file api/.env` from the repo root, from anywhere in the repo:

```bash
bin/dc up -d                     # start db, web and frontend
bin/dc ps                        # what's running
bin/dc logs --tail 50 web        # Rails log
bin/dc web bin/rails test        # minitest suite
bin/dc web bin/rails c           # Rails console (add -it: bin/dc exec -it web bin/rails c)
bin/dc web bin/rails import_tracks
bin/dc down                      # stop (keeps the database)
```

Edits on the Mac take effect immediately: Rails reloads code, Vite hot-reloads the UI. Rebuild
(`bin/dc build web` or `bin/dc build frontend`) only after changing a Dockerfile, `Gemfile` or
`package.json`.

The `web` entrypoint runs `bundle install` and `db:prepare` on boot. `api/db/schema.rb` is the
source of truth for the schema.

---

## 🎛️ Thin Max for Live device (JampleLive)

`m4l/JampleLive.amxd` is the Max for Live instrument, and it holds no logic. Rails picks the
slice, cuts it to a WAV with ffmpeg (3 ms fades, source sample rate kept), and replies with a message Max
passes straight to `buffer~`.

- Each button sends `GET http://localhost:3000/m4l/<command>/<voice id>`. The commands are `random`, `current`,
  `back`, `forward`, `earlier`, `later`, `grow`, `shrink`, `nudge_earlier`, `nudge_later` and `keep`
  (see `api/app/controllers/m4l_controller.rb`).
- The reply is `{"load": ["replace", "<path>.wav"], "label": "Artist - Title | onsets 40-60"}`, or just a
  `label` when there is nothing new to load.
- Slices are written to `api/public/slices/<voice id>/` (gitignored, newest 50 kept per device). `api/` is
  bind-mounted, so the Mac sees them right away. `HOST_APP_DIR` (the Mac path of `api/`) defaults to
  `api/` under the folder compose runs from, and can be overridden in `api/.env`.
- `keep` copies the slice to `~/Music/jample_slices` (mounted at `/jample_slices` in the `web` container) and
  replies with `reveal`, the file's Mac path. `m4l/jample_reveal.js` (node.script, Max's built-in Node)
  shows it in Finder; keep it in the same folder as the `.amxd`.
- The device is generated: edit `m4l/build_device.py` and run
  `python3 m4l/build_device.py`. Don't edit the `.amxd` or `.maxpat` by hand.
- The voice id is stored with the Live set; a new device picks a random one.

---

## ⚙️ Environment

`api/.env` (not committed) holds `POSTGRES_USER`, `POSTGRES_PASSWORD`, `POSTGRES_DB`,
`DATABASE_URL`, `MUSIC_DIR` (the library path inside the container) and `HOST_MUSIC_DIR` (the
same folder on the Mac). The music folder is mounted read-only.

Optional:

| Variable | Default | What it does |
|---|---|---|
| `JAMPLE_BPM_VARIANCE` | `2` | Percent tolerance for tempo searches. `~120BPM` matches tracks from 117.6 to 122.4 BPM. |

### Searching by tempo

In the Filtered Tracks search box, `~120BPM` (case-insensitive, `~120 bpm` also works) filters to
tracks whose detected BPM is within `JAMPLE_BPM_VARIANCE` percent of 120. Other words narrow it
further, e.g. `funk ~120bpm` runs the normal tag search inside that tempo range. Tracks with no
clear beat have a nil BPM and never match. Detected tempos are folded into 70-180 BPM, so a
60 BPM track is stored, and found, as 120. The variance is read on each search; after changing it
in `.env`, recreate the web container (`bin/dc up -d web`).

---

## 🧪 Running Tests

```bash
bin/dc web bin/rails test
```

Tests use minitest and a separate `jample_test` database. `DATABASE_URL` from `.env` would otherwise point
the test environment at development, so `api/config/test_database.rb` swaps the database name, and
`test/test_helper.rb` refuses to run against any database not ending in `_test`. To create it:
`bin/dc web bash -c 'RAILS_ENV=test bin/rails db:create db:schema:load'`.

---

## 📦 Building a Release Image (developers only)

Jample.app (`macapp/`) is how musicians install Jample. The Docker release image below predates
it and is kept for developers: testing a production build in a container, or running Jample on
a machine without the app.

The dev stack above reads your source files live. The release stack in `release/` is what
musicians run: a prebuilt image with Rails in production mode and the React UI built in, so it
does not pick up code changes until you rebuild it. Rebuild when you cut a release, not after
every edit.

### 1. Build the image

From the repo root:

```bash
bin/build-release            # tags jample-web:latest and jample-web:<git commit>
bin/build-release 0.1.0      # or tag an explicit version
```

This builds `api/Dockerfile.release` with `api/` as the context and `frontend/` as a second,
named context for the UI. `api/Dockerfile.release.dockerignore` keeps `api/.env` and local data
out of the image. Code-only rebuilds reuse the cached gem and npm layers; a
`Gemfile` or `package.json` change takes longer.

### 2. Run or update the release stack

```bash
cd release
cp jample.env.example jample.env   # first time only; set JAMPLE_MUSIC_DIR
docker compose --env-file jample.env up -d
```

`up -d` replaces the web container with the new image. Database migrations run at start-up,
and the database (Docker volume `jample_db`) and imported tracks are kept. First import:
`docker compose --env-file jample.env exec web bin/rails import_tracks`.

### 3. Try it next to the dev stack

The dev stack already uses port 3000, so run the release stack on another port and project name:

```bash
cd release
JAMPLE_PORT=3001 docker compose -p jample-try --env-file jample.env up -d
curl localhost:3001/m4l/random/1
```

The Max device only talks to port 3000, so test the release on 3001 with curl or the browser.

### 4. Publish to a registry

Until an image is published, only a Mac that has run `bin/build-release` can run the Docker
release. Publishing puts it on the GitHub Container Registry as `ghcr.io/famulus/jample-web`.
(Jample.app doesn't use the image: it bundles its own server, see `macapp/README.md`.)

The setup is done; publishing is these steps, the first time:

1. **Push the image**, either way:
   - From GitHub: Actions > Release image > Run workflow, and enter a version such as `0.1.0`
     (`.github/workflows/release-image.yml`, no token needed).
   - From this Mac: create a classic personal access token with the `write:packages` scope,
     `docker login ghcr.io -u <your GitHub username>` with the token as the password, then
     `JAMPLE_IMAGE=ghcr.io/famulus/jample-web bin/build-release 0.1.0 --push`. It refuses to
     push from a tree with uncommitted changes.
2. **Make the package public**: GitHub > your profile > Packages > jample-web > Package
   settings > Change visibility. New packages start private, which would make every user log in.
3. **Make it the default**: in `release/compose.yml`, change `${JAMPLE_IMAGE:-jample-web}` to
   `${JAMPLE_IMAGE:-ghcr.io/famulus/jample-web}`. Developers who want their local build can
   still set `JAMPLE_IMAGE=jample-web` in `jample.env`.

For later releases, repeat step 1 with a new version; `release/` users run
`docker compose --env-file jample.env pull` followed by `up -d`. Images are Apple Silicon only
for now, because `api/Gemfile.lock` lists only `aarch64-linux` among the Linux platforms.

See `release/README.md` for the musician-facing instructions.

---

## 🐞 Debugging Rails inside Docker

Put `binding.break` (the `debug` gem) in the code, then run the server in the foreground so you
can type at the breakpoint:

```bash
bin/dc stop web
bin/dc run --rm --service-ports web bin/rails s -b 0.0.0.0
```

---

## 🧹 Troubleshooting

- **`bin/dc ps` shows nothing:** the stack is down; `bin/dc up -d`.
- **docker itself errors:** Docker Desktop isn't running.
- **Port 3000 already in use:** `lsof -nP -iTCP:3000 -sTCP:LISTEN`.
- **Gem or package added but not picked up:** `bin/dc build web` / `bin/dc build frontend`, then
  `bin/dc up -d`.

---

## To do

- Remove hardcoded references in the Max patches.
- Update the Max device in the repo.
- What about bindings?

---

## 🧾 License

MIT © 2025 Your Name  
Feel free to modify, extend, and adapt this setup for your own projects.
