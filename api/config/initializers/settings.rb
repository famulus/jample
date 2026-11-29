PATCH_DIRECTORY = Rails.root.join('public', 'patch').to_s

MUSIC_DIR = ENV["MUSIC_DIR"] # the music directory from inside the container.
HOST_MUSIC_DIR = ENV["HOST_MUSIC_DIR"] # the same music directory from the mac user.

YOUTUBE_SOURCE_TRACKS = ENV["HOST_MUSIC_DIR"]

# Slices rendered for the Max for Live device (see Slice). In development api/ is bind-mounted
# into the container, so a file under SLICE_DIR is also on the Mac under HOST_SLICE_DIR.
# The release image has no bind-mounted source, so release/compose.yml mounts a Mac folder and
# sets SLICE_DIR and HOST_SLICE_DIR directly.
SLICE_DIR = ENV["SLICE_DIR"].presence || Rails.root.join('public', 'slices').to_s
HOST_APP_DIR = ENV["HOST_APP_DIR"] # api/ as seen from the Mac, e.g. /Users/me/jample/api
HOST_SLICE_DIR = ENV["HOST_SLICE_DIR"].presence ||
                 (HOST_APP_DIR.present? ? File.join(HOST_APP_DIR, 'public', 'slices') : nil)
KEEP_DIR = ENV["KEEP_DIR"] # where "keep" copies slices, inside the container
HOST_KEEP_DIR = ENV["HOST_KEEP_DIR"] # the same folder on the Mac (~/Music/jample_slices)
