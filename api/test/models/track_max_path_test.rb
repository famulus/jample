require "test_helper"

# Paths handed to Max for Live must not be shell-escaped: Max keeps the backslash in "\(" etc.
# and buffer~ can't find the file. Only space, comma and semicolon are escaped.
class TrackMaxPathTest < ActiveSupport::TestCase
  def track_at(relative)
    Track.new(path_and_file: File.join(MUSIC_DIR.to_s, relative))
  end

  test "max_escape leaves shell metacharacters alone" do
    path = "/m/Man Man/08 Harpoon Fever (Queequeg's Playhouse) [Live] #1 & $5 – Café.mp3"
    assert_equal "/m/Man\\ Man/08\\ Harpoon\\ Fever\\ (Queequeg's\\ Playhouse)\\ [Live]\\ #1\\ &\\ $5\\ –\\ Café.mp3",
                 Track.max_escape(path)
  end

  test "max_escape escapes Max separators" do
    assert_equal "a\\,b\\;c\\ d", Track.max_escape("a,b;c d")
  end

  test "native_path_name swaps the container prefix for the Mac one" do
    track = track_at("Ghost In The Machine (1981)/One World (Not Three).mp3")
    expected = "#{HOST_MUSIC_DIR}/Ghost In The Machine (1981)/One World (Not Three).mp3".gsub(" ", "\\ ")
    assert_equal expected, track.native_path_name
  end

  test "native_path_name only replaces the leading music dir" do
    track = track_at("x#{MUSIC_DIR}/song.mp3")
    assert track.native_path_name.start_with?(HOST_MUSIC_DIR.to_s.gsub(" ", "\\ "))
    assert_includes track.native_path_name, "x#{MUSIC_DIR}/song.mp3".gsub(" ", "\\ ")
  end

  test "escaped_path_and_file is still shell-safe for mp3splt" do
    track = track_at("a (b).mp3")
    assert_equal Shellwords.escape(track.path_and_file), track.escaped_path_and_file
  end
end
