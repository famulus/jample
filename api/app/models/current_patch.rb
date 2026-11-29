class CurrentPatch < ApplicationRecord

  def self.get_current_filter_set
    filter_set_for(CurrentPatch.last.subset_search_string)
  end

  # The ids of the tracks a search string selects (see JampleController#set_filter).
  # A blank string selects every track with enough onsets. Deleted tracks are never selected.
  def self.filter_set_for(subset_search_string)
    if subset_search_string.blank?
      return Track.omit_empty_onsets.pluck(:id)
    end
    target_bpm, text = Track.parse_bpm_query(subset_search_string)
    if target_bpm
      # "~120BPM", optionally with other search words: "funk ~120BPM".
      scope = Track.omit_empty_onsets.near_bpm(target_bpm)
      scope = scope.mp3_search(text) if text.present?
      return scope.pluck(:id)
    end

    track_id_lookup = Track.kept.find_by(id: subset_search_string)
    if track_id_lookup.present?
      subset_of_tracks = [track_id_lookup.id.to_s]
    else
      subset_of_tracks = Track.omit_empty_onsets.mp3_search(subset_search_string).pluck(:id) # TODO: this line gets slow as the found set grows
    end

    return subset_of_tracks
  end


end
