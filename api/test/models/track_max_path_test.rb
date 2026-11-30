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

  # The native Mac app runs Rails on the Mac, so MUSIC_DIR and HOST_MUSIC_DIR are the same.
  test "host_path leaves the path alone when the music dir is the same on both sides" do
    dir = "/Users/me/Music/My Library (2024) [A&B] $x"
    path = "#{dir}/Artist/01 Song.mp3"
    assert_equal path, Track.host_path(path, music_dir: dir, host_music_dir: dir)
  end

  test "host_path swaps a container prefix that contains regex characters" do
    assert_equal "/Users/me/Music/a.mp3",
                 Track.host_path("/music (lib)/a.mp3", music_dir: "/music (lib)", host_music_dir: "/Users/me/Music")
  end

  test "host_path keeps backslashes and \\0 in the Mac folder literally" do
    assert_equal "/Users/me/x\\0y/a.mp3",
                 Track.host_path("/music/a.mp3", music_dir: "/music", host_music_dir: "/Users/me/x\\0y")
  end
end
