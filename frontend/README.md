# Jample web UI

React 18 + Vite. Search and browse the library (including tempo searches like `funk ~120bpm`),
see recently imported tracks.

In development it runs in the `frontend` container on http://localhost:5173 and talks to Rails on
http://localhost:3000 (`src/api.js`; override with `VITE_JAMPLE_API`). Source is bind-mounted, so
edits hot-reload.

```bash
bin/dc up -d frontend
bin/dc logs --tail 50 frontend
bin/dc frontend npm run build -- --outDir /tmp/jample-dist   # build check, keeps dist/ out of the repo
```

The release image (`api/Dockerfile.release`) builds this UI with `VITE_JAMPLE_API=""` and serves it
from Rails' `public/`. There are no frontend tests yet.
