require "test_helper"

# POST /set_filter: the web UI's search. It sends an empty filter on first load, which should
# list the whole library (every track with enough onsets), capped at FILTER_LIST_LIMIT.
class JampleControllerTest < ActionDispatch::IntegrationTest
  ONSETS = (0...30).map { |i| format("%.6f", i * 0.5) } # enough for omit_empty_onsets

  setup do
    @current = CurrentPatch.create!(subset_search_string: "something old")
  end

  def make_track(name, onsets: ONSETS, **attrs)
    Track.create!(path_and_file: "/music/#{name}.mp3", onset_times: onsets,
                  onset_count: onsets.size, title: name, **attrs)
  end

  def set_filter(text)
    post "/set_filter", params: { filter_text: text }, as: :json
    assert_response :success
    response.parsed_body
  end

  test "an empty filter lists every track with enough onsets" do
    tracks = [make_track("one", bpm: 120.0), make_track("two"), make_track("three")]
    sparse = make_track("sparse", onsets: ["0.5"])

    body = set_filter("")

    assert_equal "", body["current_filter"]
    assert_equal 3, body["current_filter_size"]
    assert_equal tracks.map { |t| t.id.to_s }.sort, body["filter_set_tracks"].map { |t| t["id"].to_s }.sort
    refute_includes body["filter_set_tracks"].map { |t| t["id"].to_s }, sparse.id.to_s
    assert_equal "", @current.reload.subset_search_string
  end

  test "* is the same as an empty filter" do
    make_track("one")
    make_track("two")

    body = set_filter("*")

    assert_equal "", body["current_filter"]
    assert_equal 2, body["current_filter_size"]
    assert_equal 2, body["filter_set_tracks"].size
  end

  test "a missing filter_text is treated as empty" do
    make_track("one")

    post "/set_filter", params: {}, as: :json
    assert_response :success

    assert_equal 1, response.parsed_body["current_filter_size"]
  end

  test "the list is capped but the size counts every match" do
    limit = JampleController::FILTER_LIST_LIMIT
    (limit + 5).times { |i| make_track("track #{i}") }

    body = set_filter("")

    assert_equal limit + 5, body["current_filter_size"]
    assert_equal limit, body["filter_set_tracks"].size
  end

  test "listed tracks carry only the fields the list shows" do
    make_track("one", artist: "Funk Band", bpm: 120.0)

    track = set_filter("")["filter_set_tracks"].first

    assert_equal %w[artist bpm id path_and_file title], track.keys.sort
    assert_equal "Funk Band", track["artist"]
    assert_in_delta 120.0, track["bpm"].to_f
  end

  test "a ~BPM search still narrows the list" do
    at_120 = make_track("at 120", bpm: 120.0)
    make_track("at 90", bpm: 90.0)

    body = set_filter("~120bpm")

    assert_equal 1, body["current_filter_size"]
    assert_equal [at_120.id.to_s], body["filter_set_tracks"].map { |t| t["id"].to_s }
  end

  test "a track id lists just that track" do
    one = make_track("one")
    make_track("two")

    body = set_filter(one.id.to_s)

    assert_equal 1, body["current_filter_size"]
    assert_equal [one.id.to_s], body["filter_set_tracks"].map { |t| t["id"].to_s }
  end
end
