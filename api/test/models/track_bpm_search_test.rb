require "test_helper"

# "~120BPM" in the Filtered Tracks search (CurrentPatch.get_current_filter_set) keeps tracks
# whose bpm is within JAMPLE_BPM_VARIANCE percent of the target.
class TrackBpmSearchTest < ActiveSupport::TestCase
  ONSETS = (0...30).map { |i| format("%.6f", i * 0.5) } # enough for omit_empty_onsets

  setup do
    @original_variance = ENV["JAMPLE_BPM_VARIANCE"]
    ENV.delete("JAMPLE_BPM_VARIANCE")

    @at_120   = make_track("at 120", 120.0, artist: "Funk Band")
    @at_117_6 = make_track("at 117.6", 117.6)   # exactly -2%
    @at_122_4 = make_track("at 122.4", 122.4)   # exactly +2%
    @at_117_5 = make_track("at 117.5", 117.5)   # just outside -2%
    @at_122_5 = make_track("at 122.5", 122.5)   # just outside +2%
    @at_128   = make_track("at 128", 128.0, artist: "Funk Band")
    @no_beat  = make_track("no beat", nil)
    @current = CurrentPatch.create!
  end

  teardown do
    if @original_variance.nil?
      ENV.delete("JAMPLE_BPM_VARIANCE")
    else
      ENV["JAMPLE_BPM_VARIANCE"] = @original_variance
    end
  end

  def make_track(name, bpm, **attrs)
    Track.create!(path_and_file: "/music/#{name}.mp3", bpm: bpm, onset_times: ONSETS,
                  onset_count: ONSETS.size, title: name, **attrs)
  end

  def search(text)
    @current.update!(subset_search_string: text)
    CurrentPatch.get_current_filter_set.map(&:to_s).sort
  end

  def ids(*tracks)
    tracks.map { |t| t.id.to_s }.sort
  end

  test "parse_bpm_query reads ~NNNBPM in any case, with or without spaces" do
    ["~120BPM", "~120bpm", "~120 bpm", "~ 120 BPM", " ~120Bpm "].each do |q|
      assert_equal [120.0, ""], Track.parse_bpm_query(q), q
    end
    assert_equal [92.5, ""], Track.parse_bpm_query("~92.5bpm")
    assert_equal [120.0, "funk band"], Track.parse_bpm_query("funk ~120bpm band")
  end

  test "parse_bpm_query leaves other searches alone" do
    ["120BPM", "~120", "~bpm", "bpm", "~120bpmx", ""].each do |q|
      assert_nil Track.parse_bpm_query(q).first, q
    end
  end

  test "~120BPM keeps tracks within 2% by default, edges included" do
    assert_equal ids(@at_120, @at_117_6, @at_122_4), search("~120BPM")
  end

  test "~120 bpm (lower case, with a space) gives the same tracks" do
    assert_equal search("~120BPM"), search("~120 bpm")
  end

  test "tracks with no detected BPM never match" do
    refute_includes search("~120BPM"), @no_beat.id.to_s
  end

  test "JAMPLE_BPM_VARIANCE widens or narrows the match" do
    ENV["JAMPLE_BPM_VARIANCE"] = "10"
    assert_equal ids(@at_120, @at_117_6, @at_122_4, @at_117_5, @at_122_5, @at_128), search("~120BPM")

    ENV["JAMPLE_BPM_VARIANCE"] = "0"
    assert_equal ids(@at_120), search("~120BPM")
  end

  test "a bad JAMPLE_BPM_VARIANCE falls back to 2%" do
    ["", "abc", "-5"].each do |value|
      ENV["JAMPLE_BPM_VARIANCE"] = value
      assert_equal 2.0, Track.bpm_variance_percent, value.inspect
    end
  end

  test "other words in the search narrow the tempo match with the tag search" do
    @at_120.update!(mp3_tag: { "artist" => "Funk Band" })
    @at_128.update!(mp3_tag: { "artist" => "Funk Band" })
    @at_122_4.update!(mp3_tag: { "artist" => "Polka Group" })

    assert_equal ids(@at_120), search("funk ~120bpm")
  end

  test "tracks without enough onsets are still left out" do
    sparse = Track.create!(path_and_file: "/music/sparse.mp3", bpm: 120.0, onset_times: ["0.5"], onset_count: 1)
    refute_includes search("~120BPM"), sparse.id.to_s
  end
end
