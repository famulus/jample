class AddTempoConfidenceToTracks < ActiveRecord::Migration[8.1]
  def change
    # aubio's beat-tracking confidence (see Track#detect_tempo). Kept so the threshold for
    # leaving bpm empty can be changed later without re-analysing the library.
    add_column :tracks, :tempo_confidence, :float
  end
end
