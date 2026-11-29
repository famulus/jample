class CurrentPatch < ApplicationRecord

  def self.get_current_filter_set
    # puts "\n\nbegin filter\n\n"
    subset_search_string = CurrentPatch.last.subset_search_string
    if subset_search_string.blank? || subset_search_string == ''
      return Track.omit_empty_onsets.pluck(:id)
    end
    target_bpm, text = Track.parse_bpm_query(subset_search_string)
    if target_bpm
      # "~120BPM", optionally with other search words: "funk ~120BPM".
      scope = Track.omit_empty_onsets.near_bpm(target_bpm)
      scope = scope.mp3_search(text) if text.present?
      return scope.pluck(:id)
    end

    track_id_lookup = Track.find(subset_search_string) rescue nil
    if track_id_lookup.present?
      subset_of_tracks = [track_id_lookup.id.to_s]
    else
      subset_of_tracks = Track.omit_empty_onsets.mp3_search(subset_search_string).pluck(:id) # TODO: this line gets slow as the found set grows
    end

    puts subset_of_tracks

    # puts "\n\n\nend filter\n\n"
    return subset_of_tracks
  end


end
