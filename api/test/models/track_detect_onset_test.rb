require "test_helper"
require "open3"

# Track#detect_onset runs aubioonset on the track's file and stores the onset times.
# The fixtures have names taken from the real library that break naive shell quoting. Their audio
# is synthetic: a 440 Hz pulse twice a second (Magic Window is silence).
class TrackDetectOnsetTest < ActiveSupport::TestCase
  FIXTURES = Rails.root.join("test/fixtures/files")

  # Onset count straight from aubioonset with no shell involved: the ground truth.
  def reference_onset_count(path)
    out, _err, status = Open3.capture3("aubioonset", "-i", path.to_s)
    assert status.success?, "reference aubioonset run failed for #{path}"
    out.split("\n").size
  end

  def track_for(name)
    path = FIXTURES.join(name)
    assert path.exist?, "missing fixture #{path}"
    Track.create!(path_and_file: path.to_s)
  end

  # Capture what detect_onset writes to Rails.logger.
  def with_captured_log
    io = StringIO.new
    original = Rails.logger
    Rails.logger = ActiveSupport::Logger.new(io)
    yield
    io.string
  ensure
    Rails.logger = original
  end

  {
    "dollar sign" => "01 Palace [A$AP Rocky].mp3",
    "backtick"    => "16 I`ve Been Away.mp3",
    "double quote" => "02.12. \"Hell Drivers\".mp3",
  }.each do |label, name|
    test "detects onsets for a path containing a #{label}" do
      track = track_for(name)
      expected = reference_onset_count(track.path_and_file)
      assert_operator expected, :>, 0, "fixture should have onsets"

      track.detect_onset
      track.reload

      assert_equal expected, track.onset_count
      assert_equal expected, track.onset_times.size
    end
  end

  test "a silent track yields no onsets without raising" do
    track = track_for("Boards of Canada - 23 - Magic Window.mp3")

    track.detect_onset
    track.reload

    assert_equal 0, track.onset_count
    assert_equal [], track.onset_times
  end

  test "a FLAC file is analysed too" do
    track = track_for("03. I Dreamed I Saw St. Augustine.flac")
    expected = reference_onset_count(track.path_and_file)

    track.detect_onset
    track.reload

    assert_equal expected, track.onset_count
  end

  test "an empty (0-byte) file is handled gracefully and the failure is logged" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "empty.mp3")
      File.write(path, "")
      track = Track.create!(path_and_file: path)

      log = with_captured_log do
        assert_nothing_raised { track.detect_onset }
      end
      track.reload

      assert_equal [], track.onset_times
      assert_match(/aubioonset failed/i, log)
      assert_includes log, path
    end
  end

  test "a missing file is handled gracefully and the failure is logged" do
    path = "/nonexistent/dir/missing.mp3"
    track = Track.create!(path_and_file: path)

    log = with_captured_log do
      assert_nothing_raised { track.detect_onset }
    end

    assert_equal [], track.reload.onset_times
    assert_match(/aubioonset failed/i, log)
  end
end
