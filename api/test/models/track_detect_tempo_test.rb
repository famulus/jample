require "test_helper"
require "open3"

# Track#detect_tempo runs aubiotrack on the track's file and stores beat times and BPM.
# The "drum loop" fixtures are synthetic: a kick on every beat and a noise hat on the off-beat,
# at the tempo in the file name. "ambient pad no beat" is two slowly swelling sine tones with
# no pulse, the case where aubio falls back to a default tempo with low confidence.
class TrackDetectTempoTest < ActiveSupport::TestCase
  FIXTURES = Rails.root.join("test/fixtures/files")
  TOLERANCE = 1.5 # BPM

  def track_for(name)
    path = FIXTURES.join(name)
    assert path.exist?, "missing fixture #{path}"
    Track.create!(path_and_file: path.to_s)
  end

  def with_captured_log
    io = StringIO.new
    original = Rails.logger
    Rails.logger = ActiveSupport::Logger.new(io)
    yield
    io.string
  ensure
    Rails.logger = original
  end

  [90, 120, 128].each do |tempo|
    test "detects #{tempo} BPM in a drum loop" do
      track = track_for("drum loop #{tempo} bpm.mp3")

      track.detect_tempo
      track.reload

      assert_in_delta tempo, track.bpm.to_f, TOLERANCE
      assert_operator track.beat_times.size, :>=, Track::MIN_BEATS_FOR_BPM
      assert_operator track.tempo_confidence, :>=, Track::MIN_TEMPO_CONFIDENCE
    end
  end

  test "a track with no steady pulse gets no BPM but keeps its beats and confidence" do
    track = track_for("ambient pad no beat.mp3")

    track.detect_tempo
    track.reload

    assert_nil track.bpm
    assert_operator track.beat_times.size, :>=, Track::MIN_BEATS_FOR_BPM, "aubio still guesses a grid"
    assert_operator track.tempo_confidence, :<, Track::MIN_TEMPO_CONFIDENCE
  end

  test "beat times match aubiotrack's own output" do
    track = track_for("drum loop 120 bpm.mp3")
    out, _err, status = Open3.capture3("aubiotrack", "-i", track.path_and_file)
    assert status.success?

    track.detect_tempo

    assert_equal out.split("\n"), track.reload.beat_times
  end

  test "works for a path containing a dollar sign" do
    track = track_for("01 Palace [A$AP Rocky].mp3")

    log = with_captured_log { track.detect_tempo }

    refute_nil track.reload.beat_times
    refute_match(/aubio_tempo failed/i, log)
  end

  test "a silent track gets no BPM without raising" do
    track = track_for("Boards of Canada - 23 - Magic Window.mp3")

    track.detect_tempo
    track.reload

    assert_nil track.bpm
    refute_nil track.beat_times, "the track should be marked as analysed"
  end

  test "a missing file is handled gracefully and the failure is logged" do
    track = Track.create!(path_and_file: "/nonexistent/dir/missing.mp3")

    log = with_captured_log do
      assert_nothing_raised { track.detect_tempo }
    end
    track.reload

    assert_equal [], track.beat_times
    assert_nil track.bpm
    assert_nil track.tempo_confidence
    assert_match(/aubio_tempo failed/i, log)
  end

  test "an analysed track is not analysed again" do
    track = Track.create!(path_and_file: "/nonexistent/x.mp3", beat_times: ["0.5"], bpm: 99)

    track.detect_tempo

    assert_equal 99, track.reload.bpm
  end

  # Track.bpm_from_beats on its own, no aubio involved.

  def beats(bpm, count: 32, start: 0.3)
    Array.new(count) { |i| (start + i * 60.0 / bpm).round(6).to_s }
  end

  test "bpm_from_beats reads a steady grid" do
    assert_in_delta 100.0, Track.bpm_from_beats(beats(100)), 0.05
  end

  test "bpm_from_beats ignores a missed beat" do
    grid = beats(120)
    grid.delete_at(10)
    assert_in_delta 120.0, Track.bpm_from_beats(grid), 0.05
  end

  test "bpm_from_beats folds half and double tempo into range" do
    assert_in_delta 120.0, Track.bpm_from_beats(beats(60)), 0.05
    assert_in_delta 100.0, Track.bpm_from_beats(beats(200)), 0.05
  end

  test "bpm_from_beats needs enough beats" do
    assert_nil Track.bpm_from_beats(beats(120, count: Track::MIN_BEATS_FOR_BPM - 1))
    assert_nil Track.bpm_from_beats([])
  end

  test "bpm_from_beats leaves the BPM empty when the beats have no steady pulse" do
    # Gaps wandering between 0.35 s and 0.75 s: aubiotrack's output on free-time music.
    gaps = [0.35, 0.6, 0.45, 0.75, 0.4, 0.55, 0.7, 0.38, 0.5, 0.65, 0.42, 0.72]
    times = gaps.each_with_object([0.2]) { |g, acc| acc << acc.last + g }
    assert_nil Track.bpm_from_beats(times)
  end

  test "bpm_from_beats keeps the BPM when a minority of gaps are off" do
    grid = beats(120).map(&:to_f)
    # Moving one beat throws off the gap on each side of it: 5 beats -> 10 of 31 gaps off.
    [3, 9, 15, 21, 27].each { |i| grid[i] += 0.17 }
    assert_in_delta 120.0, Track.bpm_from_beats(grid), 0.05
  end

  test "bpm_from_beats leaves the BPM empty when the tempo drifts" do
    # Sections alternate between 90 and 130 BPM: most gaps agree with the median (so the
    # steady-fraction check passes) but the local tempo keeps moving.
    times = [0.0]
    [90, 130, 90, 130, 90, 130, 90].each do |section|
      Track::TEMPO_WINDOW.times { times << times.last + 60.0 / section }
    end
    assert_operator Track.tempo_drift(times.each_cons(2).map { |a, b| b - a }), :>, Track::MAX_TEMPO_DRIFT
    assert_nil Track.bpm_from_beats(times)
  end

  test "bpm_from_beats ignores a jump to double time when measuring drift" do
    times = beats(100, count: 48).map(&:to_f)
    times += beats(200, count: 48, start: times.last + 0.3).map(&:to_f)
    refute_nil Track.bpm_from_beats(times)
  end
  def with_env(name, value)
    old = ENV[name]
    ENV[name] = value
    yield
  ensure
    ENV[name] = old
  end

  test "tempo_command runs the Python script when JAMPLE_TEMPO_CMD is unset or blank" do
    [nil, "", "  "].each do |value|
      with_env("JAMPLE_TEMPO_CMD", value) do
        assert_equal ["python3", Track::TEMPO_SCRIPT], Track.tempo_command
      end
    end
  end

  test "tempo_command runs the binary JAMPLE_TEMPO_CMD names" do
    with_env("JAMPLE_TEMPO_CMD", "/opt/jample/tools/jample_tempo") do
      assert_equal ["/opt/jample/tools/jample_tempo"], Track.tempo_command
    end
  end

  test "detect_tempo uses JAMPLE_TEMPO_CMD and passes it the track path" do
    Dir.mktmpdir do |dir|
      log = File.join(dir, "args")
      fake = File.join(dir, "fake tempo")
      beats = (0...16).map { |i| %("#{format('%.6f', i * 0.5)}") }.join(", ")
      File.write(fake, <<~SH)
        #!/bin/sh
        printf '%s' "$1" > #{Shellwords.escape(log)}
        echo '{"beats": [#{beats}], "confidence": 0.9}'
      SH
      File.chmod(0o755, fake)
      track = track_for("drum loop 120 bpm.mp3")

      with_env("JAMPLE_TEMPO_CMD", fake) { track.detect_tempo }
      track.reload

      assert_equal track.path_and_file, File.read(log)
      assert_equal 16, track.beat_times.size
      assert_in_delta 0.9, track.tempo_confidence, 0.0001
      assert_in_delta 120.0, track.bpm.to_f, 0.05
    end
  end
end
