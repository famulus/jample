# Jample API + Frontend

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

`maxJample/JampleThin.amxd` replaces Jample04 with a device that holds no logic. Rails picks the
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

## 🎛️ Max for Live device (Jample04)

The old instrument (now archived) is the preset `archival/maxJample/Jample04-1.adv`. The `.adv` is a gzipped
Ableton XML preset (saved by Live 12.2.6). It doesn't contain the patch; it points to
`~/Music/Ableton/User Library/Presets/Instruments/Max Instrument/Imported/Jample04.amxd`, and it stores:

- `voice_id` = `36782224`: the `pattr` value that identifies this device to the API as a `Voice`
- 8 `live.button`s and 1 `live.toggle` (all off)
- an empty `pattrstorage tinyJample` blob

The `.amxd` it points to is not in this repo. The `archival/maxJample/Jample04.amxd` here is an older version that reads
`track_path` instead of `native_path_name`. Don't edit `.adv` or `.amxd` files by hand.

### How a random sample is loaded

1. The randomize `live.button` goes through a `gate` that the `live.toggle` opens. It sends
   `get http://localhost:3000/randomize_voice/<voice_id>` to `maxurl`.
2. `maxurl` → `dict.unpack body:` → `dict.deserialize` fans the JSON out to one `dict.unpack` per key
   (title, artist, album, start, duration, native_path_name, the onset indices, and the four nudge URLs).
3. `duration` → `sprintf setsize %.2f` → `buffer~ ---patch 2` (sizes the buffer in ms).
4. `native_path_name`, `start` and `duration` feed `sprintf read %s %i %i`. Its output goes through `t b s` into a message
   box, and then to `buffer~ ---patch`, which `waveform~` displays.
5. MIDI: `notein` → `stripnote` → `start` on `play~ ---patch` → `plugout~`, and note-off (velocity 0) → `stop`.
6. Other buttons: back/forward through audition history (`back_one_audition`, `forward_one_audition`), shift the
   slice by one onset or grow/shrink it (the `get_slice/...` URLs from the last response), and export
   (`writewave` to `~/Music/jample_slices/slice_<random>.wav`, then reveal it in Finder via the `shell` external).
7. `js jampleLoad.js` is an unused stub.

### Known bug: the previous sample's start time is used

`dict.deserialize` fires its `dict.unpack` objects right to left by their x position: `duration:` (x=1108), then
`native_path_name:` (x=1022), then `start:` (x=993). The path goes into `sprintf`'s hot left inlet before the new
start arrives, so every `read` uses **the previous sample's start**. If that start is past the end of the new
file, nothing loads and no waveform appears. Otherwise the sample starts at the wrong place. Replaying the Rails log
reproduced every reported failure this way.

To fix it in Max, replace the three objects with one `dict.unpack native_path_name: start: duration:` and wire its
outlets 0, 1 and 2 to the `sprintf read` inlets 0, 1 and 2 (`dict.unpack` sends its outlets right to left). Keep
`duration` also going to `setsize`.

Paths sent to Max must not be shell-escaped. The API's `Track.max_escape` escapes only spaces, commas and semicolons.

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
