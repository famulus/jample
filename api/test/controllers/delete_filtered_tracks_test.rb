require "test_helper"
require "tmpdir"

# POST /delete_filtered_tracks: the web UI's "Delete" button. Tracks are only marked deleted
# (deleted_at), never removed from disk, and then drop out of every search and list.
class DeleteFilteredTracksTest < ActionDispatch::IntegrationTest
  ONSETS = (0...30).map { |i| format("%.6f", i * 0.5) } # enough for omit_empty_onsets

  setup do
    @current = CurrentPatch.create!(subset_search_string: "")
  end

  def make_track(name, onsets: ONSETS, **attrs)
    Track.create!(path_and_file: "/music/#{name}.mp3", onset_times: onsets,
                  onset_count: onsets.size, title: name, mp3_tag: { title: name }, **attrs)
  end

  def delete_tracks(filter_text, expected_count)
    post "/delete_filtered_tracks", params: { filter_text: filter_text, expected_count: expected_count }, as: :json
    response.parsed_body
  end

  def set_filter(text)
    post "/set_filter", params: { filter_text: text }, as: :json
    response.parsed_body
  end

  test "deletes only the tracks the search selects" do
    funk = [make_track("funk one"), make_track("funk two")]
    jazz = make_track("jazz")

    body = delete_tracks("funk", 2)

    assert_response :success
    assert_equal 2, body["deleted_count"]
    funk.each { |t| assert t.reload.deleted_at, "#{t.title} should be deleted" }
    assert_nil jazz.reload.deleted_at
    assert_equal 3, Track.count, "rows are kept so import doesn't bring the tracks back"
  end

  test "deleted tracks drop out of searches, the track-id lookup and recent tracks" do
    gone = make_track("funk gone")
    kept = make_track("funk kept")
    delete_tracks(gone.id.to_s, 1)
    assert_response :success

    body = set_filter("funk")
    assert_equal [kept.id.to_s], body["filter_set_tracks"].map { |t| t["id"].to_s }
    assert_equal 1, set_filter("")["current_filter_size"]
    assert_equal 0, set_filter(gone.id.to_s)["current_filter_size"]

    get "/get_recent_tracks"
    assert_equal [kept.id.to_s], response.parsed_body.map { |t| t["id"].to_s }
  end

  test "deleting again finds nothing" do
    make_track("funk")
    delete_tracks("funk", 1)

    body = delete_tracks("funk", 0)

    assert_response :success
    assert_equal 0, body["deleted_count"]
  end

  test "a blank or * search is refused" do
    track = make_track("one")

    ["", "  ", "*", nil].each do |text|
      delete_tracks(text, 1)
      assert_response :unprocessable_content
    end
    assert_nil track.reload.deleted_at
  end

  test "nothing is deleted when the count no longer matches what the user confirmed" do
    tracks = [make_track("funk one"), make_track("funk two")]

    body = delete_tracks("funk", 1)

    assert_response :conflict
    assert_equal 2, body["current_filter_size"]
    tracks.each { |t| assert_nil t.reload.deleted_at }
  end

  test "a missing or non-numeric expected_count is refused" do
    track = make_track("funk")

    post "/delete_filtered_tracks", params: { filter_text: "funk" }, as: :json
    assert_response :conflict
    delete_tracks("funk", "lots")
    assert_response :conflict
    assert_nil track.reload.deleted_at
  end

  test "the stored filter for the Max device is left alone" do
    @current.update!(subset_search_string: "jazz")
    make_track("funk")

    delete_tracks("funk", 1)

    assert_equal "jazz", @current.reload.subset_search_string
  end
end

class TrackSoftDeleteImportTest < ActiveSupport::TestCase
  FIXTURE = Rails.root.join("test/fixtures/files/01 Palace [A$AP Rocky].mp3")

  test "import_tracks doesn't bring a deleted track back" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "song.mp3")
      FileUtils.cp(FIXTURE, path)
      original = MUSIC_DIR
      silence_warnings { Object.const_set(:MUSIC_DIR, dir) }
      begin
        Track.import_tracks
        track = Track.find_by!(path_and_file: path)
        Track.soft_delete([track.id])

        assert_no_difference -> { Track.count } do
          Track.import_tracks
        end
        assert track.reload.deleted_at, "still deleted after import"
      ensure
        silence_warnings { Object.const_set(:MUSIC_DIR, original) }
      end
    end
  end
end
