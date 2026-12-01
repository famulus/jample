#!/usr/bin/env bash
# Copies the dev stack's library (the SQLite file the Docker dev server uses) into Jample.app,
# so the app starts with every track, onset, tempo and soft delete instead of a fresh import.
#
#   macapp/copy-dev-library.sh --to ~/Music/Library [--from /host_music] [--set-music-dir]
#
#   --to DIR         the music folder on the Mac (default: JAMPLE_MUSIC_DIR from the app's
#                    jample.env). Stored paths are rewritten from --from to this.
#   --from DIR       the music folder as the dev container sees it (MUSIC_DIR in the container;
#                    default: worked out from the stored paths, e.g. /host_music)
#   --set-music-dir  also set JAMPLE_MUSIC_DIR in the app's jample.env to --to (the old file is
#                    kept as jample.env.before-dev-copy-<time>). Without it, the script refuses
#                    when jample.env names a different folder, since the app's next import would
#                    then re-point tracks at that folder.
#   --source FILE    default ~/jample-data/development.sqlite3
#
# The source is only read: it's opened read-only and copied with SQLite's backup API, which is
# safe while the dev server is running. The copy goes to the app's folder
# (~/Library/Application Support/Jample, or $JAMPLE_APP_DIR) as jample.sqlite3; a database already
# there is moved aside as jample.sqlite3.before-dev-copy-<time>, never deleted. Quit Jample.app
# first. Re-running it replaces the app's database with a fresh copy the same way.
#
# Then it marks the copy as a production database, runs pending migrations with the app's own
# runtime (jample-server prepare) and checks the copy: the same track, kept and deleted counts as
# the source, and a sample of rewritten paths that exist on disk.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SOURCE="$HOME/jample-data/development.sqlite3"
FROM=""
TO=""
SET_MUSIC_DIR=""
while (($#)); do
  case "$1" in
    --source) SOURCE="$2"; shift 2 ;;
    --from) FROM="${2%/}"; shift 2 ;;
    --to) TO="${2%/}"; shift 2 ;;
    --set-music-dir) SET_MUSIC_DIR=1; shift ;;
    -h|--help) sed -n '2,26p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "unknown option $1 (see --help)" >&2; exit 64 ;;
  esac
done

STATE="${JAMPLE_APP_DIR:-$HOME/Library/Application Support/Jample}"
ENV_FILE="$STATE/jample.env"
TARGET="$STATE/jample.sqlite3"
if [[ -n "${JAMPLE_RUNTIME_DIR:-}" ]]; then RUNTIME="$JAMPLE_RUNTIME_DIR"
elif [[ -d "$HERE/build/Jample.app/Contents/Resources/runtime-$(uname -m)" ]]; then RUNTIME="$HERE/build/Jample.app/Contents/Resources/runtime-$(uname -m)"
else RUNTIME="$HERE/build/runtime"; fi
SQLITE=/usr/bin/sqlite3

die() { echo "copy-dev-library: $*" >&2; exit 1; }
sql_quote() { printf "'%s'" "${1//\'/\'\'}"; }            # an SQL string literal
t() { "$SQLITE" "$1" "$2"; }                                 # a query on a copy

env_music_dir() {
  [[ -f "$ENV_FILE" ]] || return 0
  local line
  line="$(grep -E '^[[:space:]]*(export[[:space:]]+)?JAMPLE_MUSIC_DIR=' "$ENV_FILE" | tail -1)" || return 0
  line="${line#*=}"
  line="${line#\'}"; line="${line%\'}"; line="${line#\"}"; line="${line%\"}"
  echo "${line%/}"
}

# --- checks -----------------------------------------------------------------------------------
[[ -f "$SOURCE" ]] || die "no database at $SOURCE"
[[ -x "$RUNTIME/bin/jample-server" ]] || die "no runtime at $RUNTIME; build it with macapp/build-runtime.sh and macapp/build.sh"
if [[ -s "$STATE/server.pid" ]] && kill -0 "$(cat "$STATE/server.pid")" 2>/dev/null; then
  die "Jample.app's server is running (pid $(cat "$STATE/server.pid")); quit Jample.app first"
fi

current="$(env_music_dir)"
[[ -n "$TO" ]] || TO="$current"
[[ -n "$TO" ]] || die "give the music folder with --to (jample.env doesn't name one)"
[[ -d "$TO" ]] || die "the music folder $TO doesn't exist"
if [[ -n "$current" && "$current" != "$TO" && -z "$SET_MUSIC_DIR" ]]; then
  die "jample.env has JAMPLE_MUSIC_DIR=$current, not $TO. Add --set-music-dir to switch the app to $TO."
fi

# --- copy -------------------------------------------------------------------------------------
mkdir -p "$STATE"
tmp="$STATE/jample.sqlite3.copying-$$"
trap 'rm -f "$tmp" "$tmp-wal" "$tmp-shm" "$tmp-journal"' EXIT
[[ "$tmp" != *'"'* ]] || die "the app folder's path contains a double quote"
if [[ -e "$SOURCE-wal" ]]; then
  # In use (WAL mode, with a write-ahead log): copy through SQLite's backup API, read-only.
  "$SQLITE" -readonly "$SOURCE" ".backup \"$tmp\""
else
  # Not open anywhere and fully checkpointed. A read-only SQLite connection couldn't create the
  # -shm file WAL mode needs, so copy the bytes, and make sure nothing touched the file meanwhile.
  before="$(stat -f '%z %m' "$SOURCE")"
  cp "$SOURCE" "$tmp"
  [[ "$(stat -f '%z %m' "$SOURCE")" == "$before" && ! -e "$SOURCE-wal" ]] ||
    die "the dev database changed while it was being copied; run this again"
fi
[[ "$(t "$tmp" "PRAGMA integrity_check;")" == "ok" ]] || die "the copy failed SQLite's integrity check"

if [[ -z "$FROM" ]]; then
  # The most common first path component of the stored paths, e.g. /host_music.
  FROM="$(t "$tmp" "SELECT substr(path_and_file, 1, instr(substr(path_and_file, 2), '/')) AS p
             FROM tracks WHERE path_and_file LIKE '/%' GROUP BY p ORDER BY count(*) DESC LIMIT 1;")"
  [[ -n "$FROM" ]] || die "couldn't work out the container music folder; give it with --from"
fi
FROM_SQL="$(sql_quote "$FROM")"
TO_SQL="$(sql_quote "$TO")"
match() { echo "substr($1, 1, length($FROM_SQL) + 1) = $FROM_SQL || '/'"; }   # column starts with FROM/

src_total="$(t "$tmp" "SELECT count(*) FROM tracks;")"
src_kept="$(t "$tmp" "SELECT count(*) FROM tracks WHERE deleted_at IS NULL;")"
src_deleted="$(t "$tmp" "SELECT count(*) FROM tracks WHERE deleted_at IS NOT NULL;")"
echo "Source: $SOURCE"
echo "  $src_total tracks ($src_kept kept, $src_deleted deleted)"
echo "Rewriting $FROM/... to $TO/..."


# --- rewrite paths (every column that holds one) and mark the database as production -----------
counts="$(t "$tmp" "
BEGIN;
UPDATE tracks SET path_and_file = $TO_SQL || substr(path_and_file, length($FROM_SQL) + 1)
  WHERE $(match path_and_file);
SELECT changes();
UPDATE tracks SET path_and_file_old = $TO_SQL || substr(path_and_file_old, length($FROM_SQL) + 1)
  WHERE path_and_file_old IS NOT NULL AND $(match path_and_file_old);
SELECT changes();
UPDATE ar_internal_metadata SET value = 'production', updated_at = datetime('now') WHERE key = 'environment';
COMMIT;")"
rewritten="$(sed -n 1p <<<"$counts")"
rewritten_old="$(sed -n 2p <<<"$counts")"
others="$(t "$tmp" "SELECT count(*) FROM tracks WHERE path_and_file IS NOT NULL
                    AND substr(path_and_file, 1, length($TO_SQL) + 1) != $TO_SQL || '/';")"
echo "  path_and_file rewritten: $rewritten; left as they were: $others"
echo "  path_and_file_old rewritten: $rewritten_old"
if ((others > 0)); then
  echo "  a sample of the paths left alone:"
  t "$tmp" "SELECT '    ' || path_and_file FROM tracks WHERE path_and_file IS NOT NULL
            AND substr(path_and_file, 1, length($TO_SQL) + 1) != $TO_SQL || '/' LIMIT 5;"
fi

# --- put it in place ----------------------------------------------------------------------------
stamp="$(date +%Y%m%d-%H%M%S)"
for f in "$TARGET" "$TARGET-wal" "$TARGET-shm"; do
  if [[ -e "$f" ]]; then
    mv "$f" "${f/jample.sqlite3/jample.sqlite3.before-dev-copy-$stamp}"
    echo "Moved the app's previous $(basename "$f") aside as $(basename "${f/jample.sqlite3/jample.sqlite3.before-dev-copy-$stamp}")"
  fi
done
# Fold the copy's write-ahead log in, so it's one self-contained file before it moves.
t "$tmp" "PRAGMA wal_checkpoint(TRUNCATE);" > /dev/null
rm -f "$tmp-wal" "$tmp-shm"
mv "$tmp" "$TARGET"
trap - EXIT

if [[ -n "$SET_MUSIC_DIR" && "$current" != "$TO" ]]; then
  [[ "$TO" != *"'"* ]] || die "the music folder's path contains a single quote; set JAMPLE_MUSIC_DIR by hand"
  if [[ -f "$ENV_FILE" ]]; then
    cp "$ENV_FILE" "$ENV_FILE.before-dev-copy-$stamp"
    grep -vE '^[[:space:]]*(export[[:space:]]+)?JAMPLE_MUSIC_DIR=' "$ENV_FILE.before-dev-copy-$stamp" > "$ENV_FILE" || true
  fi
  echo "JAMPLE_MUSIC_DIR='$TO'" >> "$ENV_FILE"
  echo "Set JAMPLE_MUSIC_DIR to $TO in $ENV_FILE"
fi

# --- migrate with the app's runtime, then check ------------------------------------------------
echo "Running pending migrations"
MUSIC_DIR="$TO" JAMPLE_STATE_DIR="$STATE" "$RUNTIME/bin/jample-server" prepare

fail=""
check() { [[ "$2" == "$3" ]] && echo "  $1: $2 (same as the source)" || { echo "  $1: $2, source has $3"; fail=1; }; }
echo "Checking the copy"
check "tracks" "$(t "$TARGET" "SELECT count(*) FROM tracks;")" "$src_total"
check "kept" "$(t "$TARGET" "SELECT count(*) FROM tracks WHERE deleted_at IS NULL;")" "$src_kept"
check "deleted" "$(t "$TARGET" "SELECT count(*) FROM tracks WHERE deleted_at IS NOT NULL;")" "$src_deleted"
check "environment" "$(t "$TARGET" "SELECT value FROM ar_internal_metadata WHERE key = 'environment';")" "production"
missing=0
while IFS= read -r path; do
  [[ -f "$path" ]] || { missing=$((missing + 1)); echo "  missing on disk: $path"; }
done < <(t "$TARGET" "SELECT path_and_file FROM tracks WHERE deleted_at IS NULL
                      AND substr(path_and_file, 1, length($TO_SQL) + 1) = $TO_SQL || '/' ORDER BY random() LIMIT 20;")
echo "  20 random kept tracks on disk: $((20 - missing)) of 20"
((missing == 0)) || fail=1
[[ -z "$fail" ]] || die "the copy is in place but didn't check out; the previous database is next to it"
echo "Done: $TARGET"
