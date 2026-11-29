# Jample

Jample is a sampler instrument that turns your whole music library into playable material.
Point it at a folder of songs and it imports every track, finds the onsets (the attacks of
notes and drum hits) with aubio, and, where a track has a steady beat, its tempo in BPM.
From then on you play it from Ableton Live: the JampleThin Max for Live device asks Jample
for a random slice of a random song, cut cleanly between two onsets, and loads it straight
into its sample buffer.

It's built for digging and happy accidents rather than careful sample prep:

- **Rnd** pulls a new random slice. Back and forward step through the slices you've heard.
- Earlier, later, grow, shrink and nudge move or resize the slice within the song, onset by
  onset, until it sits right.
- **Keep** saves the slice you like as a WAV (in `~/Music/jample_slices` by default) and shows
  it in Finder, ready to drop into a track.
- The web UI (http://localhost:3000 in the release stack) lets you browse and search your
  library, including by tempo, e.g. `funk ~120bpm`.
- **Jample.app** is a small Mac app that starts and stops everything for you, picks your
  music folder and imports new music, so musicians never need a terminal. See
  `macapp/README.md` and `release/README.md`.

Your music folder is only ever read, never changed. Everything else in this README is about
developing Jample.

---

## Jample API + Frontend

A full-stack Dockerized development environment for **Rails 7.1 (API mode)** and **React (Vite)**, backed by **PostgreSQL**.  
This setup provides hot-reloading for both the Rails API and the React frontend, while remaining production-deployable with minimal changes.

---

## 🧱 Project Overview

| Service | Description | Port |
|----------|--------------|------|
| `web` | Ruby on Rails 7.1 API | `3000` |
| `frontend` | React + Vite app | `5173` |
| `db` | PostgreSQL 15 | `5432` |

---

## 🎛️ Thin Max for Live device (JampleThin)

`maxJample/JampleThin.amxd` is the Max for Live instrument, and it holds no logic. Rails picks the
slice, cuts it to a WAV with ffmpeg (3 ms fades, source sample rate kept), and replies with a message Max
passes straight to `buffer~`.

- Each button sends `GET http://localhost:3000/m4l/<command>/<voice id>`. The commands are `random`, `current`,
  `back`, `forward`, `earlier`, `later`, `grow`, `shrink`, `nudge_earlier`, `nudge_later` and `keep`
  (see `api/app/controllers/m4l_controller.rb`).
- The reply is `{"load": ["replace", "<path>.wav"], "label": "Artist - Title | onsets 40-60"}`, or just a
  `label` when there is nothing new to load.
- Slices are written to `api/public/slices/<voice id>/` (gitignored, newest 50 kept per device). `api/` is
  bind-mounted, so the Mac sees them right away. `HOST_APP_DIR` (the Mac path of `api/`) defaults to the
  folder compose runs from, and can be overridden in `.env`.
- `keep` copies the slice to `~/Music/jample_slices` (mounted at `/jample_slices` in the `web` container) and
  replies with `reveal`, the file's Mac path. `maxJample/jample_reveal.js` (node.script, Max's built-in Node)
  shows it in Finder; keep it in the same folder as the `.amxd`.
- The device is generated: edit `maxJample/build_device.py` and run
  `python3 maxJample/build_device.py`. Don't edit the `.amxd` or `.maxpat` by hand.
- The voice id is stored with the Live set; a new device picks a random one.

---

## 🚀 Prerequisites

Make sure you have these installed on your local machine:

- **Docker** ≥ 20.x  
- **Docker Compose** ≥ 2.x  
- **Git**
- Optional: **VS Code** with Docker and Ruby extensions

---

## ⚙️ Environment Setup

### 1. Clone the repository

```bash
git clone https://github.com/famulus/jample.git
cd jample
```

### 2. Environment variables

Create a `.env` file at the project root (same level as `docker-compose.yml`):

```bash
POSTGRES_USER=postgres
POSTGRES_PASSWORD=postgres
POSTGRES_DB=jample_development
RAILS_ENV=development
VITE_API_URL=http://localhost:3000
```

*(If you change credentials, update them in `config/database.yml` as well.)*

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

## 🧩 Build and Run

### 1. Build images
Run once (or after Dockerfile/Gemfile/package.json changes):
```bash
docker compose build
```

### 2. Start the full stack
```bash
docker compose up
```

- Rails API: [http://localhost:3000](http://localhost:3000)  
- React frontend: [http://localhost:5173](http://localhost:5173)

Both support live reload in development mode.

---

## 💾 Database Setup

Once containers are up:
```bash
docker compose exec web bash -lc 'bin/rails db:setup'
```

If you reset the database:
```bash
docker compose exec web bash -lc 'bin/rails db:drop db:create db:migrate'
```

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

## 📦 Building a Release Image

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

This builds `api/Dockerfile.release`. `api/Dockerfile.release.dockerignore` keeps `api/.env`
and local data out of the image. Code-only rebuilds reuse the cached gem and npm layers; a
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

### 4. Publish (optional)

To share images through a registry, log in with `docker login`, then:

```bash
JAMPLE_IMAGE=ghcr.io/<owner>/jample-web bin/build-release 0.1.0 --push
```

Set the same `JAMPLE_IMAGE` (and `JAMPLE_VERSION`) in `jample.env`; users then update with
`docker compose --env-file jample.env pull` followed by `up -d`. Images are Apple Silicon only
for now, because `api/Gemfile.lock` lists only the `aarch64-linux` platform.

See `release/README.md` for the musician-facing instructions.

---

## 🧰 Useful Commands

### Rails

```bash
docker compose exec web bash                # open a shell
docker compose exec web rails c             # open Rails console
docker compose exec web bash -lc 'rails s'  # run server manually
docker compose logs -f web                  # tail Rails logs
```

### Frontend

```bash
docker compose exec frontend sh             # open frontend shell
docker compose exec frontend npm run dev    # run Vite dev server manually
docker compose logs -f frontend             # tail Vite logs
```

---

## 🐞 Debugging Rails inside Docker

### Quick breakpoints
Insert in your Rails code:
```ruby
binding.break
```

Then attach interactively:
```bash
docker compose exec -it web bash -lc 'bundle exec rails s -b 0.0.0.0 -p 3000'
```

### Remote debugger
Expose port `12345` in `docker-compose.yml`:
```yaml
ports:
  - "12345:12345"
```
Then start the server with:
```bash
docker compose exec web bash -lc 'rdbg --open --port 12345 -- bundle exec rails s'
```
Attach from your host:
```bash
rdbg -A tcp://localhost:12345
```

---

## ⚡️ Common Tasks

| Task | Command |
|------|----------|
| Start all services | `docker compose up` |
| Stop services | `docker compose down` |
| Rebuild containers | `docker compose up --build` |
| Restart Rails only | `docker compose restart web` |
| Tail all logs | `docker compose logs -f` |
| Clean up unused images | `docker system prune -af` |

---

## 🧹 Troubleshooting

- **Port 3000 already in use:**  
  ```bash
  lsof -nP -iTCP:3000 -sTCP:LISTEN
  ```
  Kill the process or change the port in `docker-compose.yml`.

- **Frontend not reachable:**  
  Check that `VITE_API_URL` matches your Rails service hostname (`http://localhost:3000` in dev).

- **Gem or package added but not picked up:**  
  ```bash
  docker compose build web      # for Gemfile updates
  docker compose build frontend # for npm/package.json updates
  ```

---

## 🧾 License

MIT © 2025 Your Name  
Feel free to modify, extend, and adapt this setup for your own projects.
