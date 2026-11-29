require "test_helper"
require "tmpdir"

# Track.import_tracks walks MUSIC_DIR for *.mp3 and imports what isn't in the database yet.
class TrackImportTracksTest < ActiveSupport::TestCase
  FIXTURE = Rails.root.join("test/fixtures/files/01 Palace [A$AP Rocky].mp3")

  # MUSIC_DIR is a top-level constant read at call time; point it at a scratch folder.
  def with_music_dir(dir)
    original = MUSIC_DIR
    silence_warnings { Object.const_set(:MUSIC_DIR, dir) }
    yield
  ensure
    silence_warnings { Object.const_set(:MUSIC_DIR, original) }
  end

  test "imports mp3s in nested folders and skips other files, dotfiles and existing tracks" do
    # Brackets in the library path itself must not be read as a glob pattern.
    Dir.mktmpdir do |tmp|
      dir = File.join(tmp, "music [lib]")
      FileUtils.mkdir_p(File.join(dir, "Artist", "Album"))
      nested = File.join(dir, "Artist", "Album", "01 Palace [A$AP Rocky].mp3")
      FileUtils.cp(FIXTURE, nested)
      FileUtils.cp(FIXTURE, File.join(dir, "._resource fork.mp3"))
      FileUtils.cp(FIXTURE, File.join(dir, "upper.MP3"))
      File.write(File.join(dir, "notes.txt"), "not audio")

      with_music_dir(dir) do
        assert_difference -> { Track.count }, 1 do
          Track.import_tracks
        end
        track = Track.find_by!(path_and_file: nested)
        assert track.onset_times.any?, "expected onsets to be detected"

        assert_no_difference -> { Track.count } do
          Track.import_tracks
        end
      end
    end
  end

  test "refuses to run without MUSIC_DIR" do
    with_music_dir(nil) do
      assert_raises(RuntimeError) { Track.import_tracks }
    end
  end
end
