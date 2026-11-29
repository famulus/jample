class AddTempoToTracks < ActiveRecord::Migration[8.1]
  def change
    # bpm from aubiotrack (see Track#detect_tempo). beat_times has no default on purpose:
    # nil means "not analysed yet", which is what tracks:detect_tempo looks for.
    add_column :tracks, :bpm, :decimal, precision: 5, scale: 1
    # A JSON array of beat times (strings). Was a Postgres text[] before the move to SQLite.
    add_column :tracks, :beat_times, :json
    add_index :tracks, :bpm
  end
end
