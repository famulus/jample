# Jample

Jample is a digital musical instrument: a sampler that slices tracks from a music library at
detected onsets and maps the slices to pads/voices. It has three parts:

| Part | Where | Runs on |
|---|---|---|
| Rails 8.1 API (Ruby 3.4.7, Postgres 16) | `api/` | Docker (`web`, `db`) |
| React + Vite UI | `api/frontend/` | Docker (`frontend`) |
| Max for Live devices | `maxJample/` (`.amxd`, `.maxpat`) | the Mac, inside Ableton Live |
| Pure Data patches | `pure_data/` (`.pd`) | the Mac |

The Mac-side instruments call the Rails API over HTTP (e.g. `get_slice/:voice`, `voice/:id`,
`randomize_voice/:id`); routes are all in `api/config/routes.rb` and go to `JampleController`.

## Development happens in Docker

`docker-compose.yml` and the Dockerfiles live in **`api/`**, not the repo root. Never install
Ruby gems or npm packages on the Mac; run everything in the containers.

Use the wrapper `bin/dc` from the repo root (it `cd`s into `api/` and calls `docker compose`):

```bash
bin/dc ps                           # is the stack up?
bin/dc up -d                        # start db, web (:3000), frontend (:5173)
bin/dc logs --tail 50 web           # Rails log
bin/dc web bin/rails test           # minitest (runs `exec -T web ...`)
bin/dc web bin/rails runner 'puts Track.count'
bin/dc web bin/rails db:migrate
bin/dc web bin/rails routes
bin/dc frontend npm run build -- --outDir /tmp/jample-dist   # build check without writing dist/ into the repo
```

If `bin/dc ps` shows nothing, the stack is down; if docker itself errors, Docker Desktop is not
running: ask the user to start it rather than trying to start it yourself.

The `web` container's entrypoint runs `bundle install` and `db:prepare` on boot. Source is
bind-mounted, so edits on the Mac take effect immediately (Rails reloads; Vite hot-reloads).
Rebuild (`bin/dc build web`) only after changing a Dockerfile, `Gemfile`, or `package.json`.

## Domain map (api/app/models)

- `Track`: an mp3 in the music library, with onset times from `aubioonset` (`detect_onset`).
  `Track.import_tracks` scans `MUSIC_DIR`.
- `Voice` / `Audition`: a playable voice and its history of auditioned slices (back/forward).
- `PatchSet` has 16 `Patch`es (pads); `Patch` holds track + start/stop onset indices and cuts
  the audio into `api/public/patch/` with `mp3splt` + `ffmpeg` (`cut_sample`).
- `CurrentPatch`: the active patch set.
- Constants come from `api/config/initializers/settings.rb`. `MUSIC_DIR` is the library path
  inside the container; `HOST_MUSIC_DIR` is the same folder on the Mac (used to hand Mac paths to
  Max/Pd via `native_path_name`).

## Rules

- **Ask before editing code or config, committing, pushing, merging, or opening a PR.** The user
  prefers working on local files; don't route work through GitHub unless asked.
- The development database holds the user's real library (thousands of tracks). Never run
  `db:drop`, `db:reset`, `db:schema:load`, `rake reset`, or `destroy_all` against development
  without explicit permission. Tests use the separate test database.
- The music library is mounted read-only. Don't write to or delete from it.
- Never read or print `api/.env` (credentials). Its keys are POSTGRES_USER/PASSWORD/DB,
  DATABASE_URL, MUSIC_DIR, HOST_MUSIC_DIR.
- `.amxd` / `.adv` files are binary Ableton devices: don't edit them. `.maxpat` and `.pd` are
  text and can be read, but changes need the user to test in Max/Pd, so propose them first.
- Shelling out is done with backticks and string interpolation; when touching those commands,
  escape paths with `Shellwords.escape` (see `Track#escaped_path_and_file`).

## Known state (as of 2026-11-28)

- Test suite is empty (`0 runs`); there are no frontend tests. Add tests alongside changes.
- `README.md` is out of date (says Rails 7.1 and rspec; it's Rails 8.1 and minitest).
- `mp3splt` is not installed in the `web` image, so `Patch#cut_sample` can't work in Docker yet.
- `db/migrate/` is empty; `db/schema.rb` is the source of truth.
- No linter is configured (no rubocop/eslint).
- `pure_data/pure_data.rb` has a hardcoded old project path and is not part of the app.
