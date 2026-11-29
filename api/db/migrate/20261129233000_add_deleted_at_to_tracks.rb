class AddDeletedAtToTracks < ActiveRecord::Migration[8.1]
  def change
    # Set when a track is deleted from the web UI (POST /delete_filtered_tracks). The row is
    # kept so Track.import_tracks doesn't re-import the mp3 (the library is read-only, so the
    # file stays), and so a deletion can be undone by clearing the column.
    add_column :tracks, :deleted_at, :datetime
    add_index :tracks, :deleted_at
  end
end
