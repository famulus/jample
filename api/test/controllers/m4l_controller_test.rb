require "test_helper"

class M4lControllerTest < ActionDispatch::IntegrationTest
  FILES = Rails.root.join("test/fixtures/files")
  VOICE = "36782224"
  HOST = "/Users/someone/jample/api/public/slices"

  setup do
    @root = Dir.mktmpdir("slices")
    @keep = Dir.mktmpdir("kept")
    Slice.root = @root
    Slice.host_root = HOST
    Slice.keep_root = @keep
    Slice.host_keep_root = "/Users/someone/Music/jample_slices"

    # 30 onsets, one every 0.5 s from 10 s, so windows are easy to check.
    @onsets = (0...30).map { |i| format("%.6f", 10 + i * 0.5) }
    @track = make_track("Boards of Canada - 23 - Magic Window.mp3", @onsets,
                        artist: "Boards of Canada", title: "Magic Window")
    CurrentPatch.create!(subset_search_string: @track.id)
  end

  teardown do
    Slice.root = SLICE_DIR
    Slice.host_root = HOST_SLICE_DIR
    Slice.keep_root = KEEP_DIR
    Slice.host_keep_root = HOST_KEEP_DIR
    FileUtils.rm_rf([@root, @keep])
  end

  def make_track(name, onsets, **attrs)
    Track.create!(path_and_file: FILES.join(name).to_s, onset_times: onsets, onset_count: onsets.size, **attrs)
  end

  def m4l(command, voice: VOICE)
    get "/m4l/#{command}/#{voice}"
    assert_response :success
    response.parsed_body
  end

  def voice
    Voice.find_by!(max_for_live_voice_id: VOICE).reload
  end

  def window
    a = voice.current_audition
    [a.start_onset_index, a.stop_onset_index]
  end

  # The container file behind a reply's Mac path.
  def local_file(reply)
    assert_equal "replace", reply["load"].first
    reply["load"].last.sub(HOST, @root)
  end

  test "random renders a slice and replies with a ready-made buffer~ message" do
    reply = m4l("random")
    path = reply["load"].last
    assert path.start_with?("#{HOST}/#{VOICE}/"), path
    assert_no_match(/\s/, path)
    assert File.size?(local_file(reply))

    start, stop = window
    assert_equal 20, stop - start
    assert_equal "Boards of Canada - Magic Window | onsets #{start}-#{stop}", reply["label"]
  end

  test "random skips tracks without enough onsets" do
    CurrentPatch.last.update!(subset_search_string: make_track("16 I`ve Been Away.mp3", @onsets.first(5)).id)
    reply = m4l("random")
    assert_nil reply["load"]
    assert_match(/enough onsets/, reply["label"])
  end

  test "current on a new voice loads a random slice" do
    reply = m4l("current")
    assert reply["load"].last.start_with?("#{HOST}/#{VOICE}/"), reply["load"].inspect
    assert File.size?(local_file(reply))
    assert_equal 1, voice.auditions.count
  end

  test "current after that replies with the same slice and adds no audition" do
    first = m4l("random")
    assert_equal first, m4l("current")
    assert_equal 1, voice.auditions.count
  end

  test "current on a new voice with no usable track explains" do
    CurrentPatch.last.update!(subset_search_string: make_track("16 I`ve Been Away.mp3", @onsets.first(5)).id)
    reply = m4l("current")
    assert_nil reply["load"]
    assert_match(/enough onsets/, reply["label"])
  end

  test "back and forward walk the audition history" do
    first = m4l("random")
    second = m4l("random")
    assert_equal first["load"], m4l("back")["load"]
    assert_match(/no earlier/, m4l("back")["label"])
    assert_equal second["load"], m4l("forward")["load"]
    assert_match(/no later/, m4l("forward")["label"])
  end

  # The server side of "each JampleLive keeps its own track": the device bug was two devices
  # sending the same voice id (see m4l/jample_voice.js); different ids never share state.
  test "two voices keep their own track and window" do
    other = make_track("01 Palace [A$AP Rocky].mp3", @onsets, artist: "A$AP Rocky", title: "Palace")
    first = m4l("random", voice: "111")
    CurrentPatch.last.update!(subset_search_string: other.id)
    second = m4l("random", voice: "222")
    assert_match(/Magic Window/, first["label"])
    assert_match(/Palace/, second["label"])

    assert_match(/Magic Window/, m4l("shrink", voice: "111")["label"])
    assert_match(/Magic Window/, m4l("current", voice: "111")["label"])
    assert_match(/Palace/, m4l("current", voice: "222")["label"])
    assert_match(/no later/, m4l("forward", voice: "111")["label"])
  end

  test "history survives new auditions (voice_id is no longer nulled)" do
    3.times { m4l("random") }
    assert_equal 3, voice.auditions.count
  end

  test "earlier, later, grow and shrink move the window by one onset" do
    m4l("random")
    voice.current_audition.update!(start_onset_index: 5, stop_onset_index: 25,
                                   start_onset_time: @onsets[5], stop_onset_time: @onsets[25])
    m4l("later");   assert_equal [6, 26], window
    m4l("earlier"); assert_equal [5, 25], window
    m4l("grow");    assert_equal [5, 26], window
    m4l("shrink");  assert_equal [5, 25], window
    assert_equal @onsets[5], voice.current_audition.start_onset_time
  end

  test "window moves stop at the ends of the track" do
    m4l("random")
    voice.current_audition.update!(start_onset_index: 9, stop_onset_index: 29,
                                   start_onset_time: @onsets[9], stop_onset_time: @onsets[29])
    reply = m4l("later")
    assert_nil reply["load"]
    assert_match(/end of track/, reply["label"])
    assert_equal [9, 29], window
  end

  test "each change renders a new file name so Max never reuses a stale buffer" do
    a = m4l("random")["load"].last
    b = m4l("shrink")["load"].last # grow fails when random picks the last window
    c = m4l("nudge_later")["load"].last
    assert_equal 3, [a, b, c].uniq.size
  end

  test "nudge moves the start by 3 ms and keeps the stop" do
    m4l("random")
    start = voice.current_audition.start_onset_time.to_d
    stop = voice.current_audition.stop_onset_time
    m4l("nudge_later")
    assert_equal start + BigDecimal("0.003"), voice.current_audition.start_onset_time.to_d
    m4l("nudge_earlier")
    assert_equal start, voice.current_audition.start_onset_time.to_d
    assert_equal stop, voice.current_audition.stop_onset_time
  end

  test "keep copies the slice into the keep folder with a readable name" do
    m4l("random")
    reply = m4l("keep")
    assert_nil reply["load"]
    name = reply["label"].delete_prefix("kept: ")
    assert_match(/\ABoards of Canada - Magic Window \d+\.\d{3}s\.wav\z/, name)
    assert File.size?(File.join(@keep, name))
    assert_equal "/Users/someone/Music/jample_slices/#{name}", reply["reveal"]
  end

  test "keep with nothing loaded explains instead of revealing" do
    reply = m4l("keep")
    assert_nil reply["reveal"]
    assert_match(/press random/, reply["label"])
  end

  test "unknown commands get a label, not an error" do
    assert_match(/unknown command/, m4l("explode")["label"])
  end

  test "missing HOST_APP_DIR is reported in the label" do
    Slice.host_root = nil
    assert_match(/HOST_APP_DIR/, m4l("random")["label"])
  end

  test "a broken track file is reported in the label" do
    @track.update!(path_and_file: "/nowhere/missing.mp3")
    assert_match(/\Aerror: source not found/, m4l("random")["label"])
  end

  # In the native Mac app Rails writes slices where Max reads them: SLICE_DIR == HOST_SLICE_DIR
  # and KEEP_DIR == HOST_KEEP_DIR. The folders here have spaces to check the Rails side copes;
  # whether buffer~ takes an unescaped space from dict.unpack hasn't been tried in Max yet.
  test "with the same slice and keep folders on both sides, replies point at the real files" do
    root = File.join(@root, "Jample Slices")
    keep = File.join(@keep, "Kept (mine)")
    Slice.root = Slice.host_root = root
    Slice.keep_root = Slice.host_keep_root = keep

    reply = m4l("random")
    assert_equal "replace", reply["load"].first
    assert reply["load"].last.start_with?("#{root}/#{VOICE}/"), reply["load"].inspect
    assert File.size?(reply["load"].last), "Max would load #{reply['load'].last}"

    kept = m4l("keep")
    assert File.size?(kept["reveal"]), "Finder would reveal #{kept['reveal']}"
    assert_equal File.join(keep, kept["label"].delete_prefix("kept: ")), kept["reveal"]
  end
end
