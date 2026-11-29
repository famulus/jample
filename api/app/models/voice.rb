class Voice   < ApplicationRecord

  DURATION_IN_SLICES = 20

  has_many :auditions, **{dependent: :destroy}
  # The current audition is stored in voices.current_audition_id. It used to be a has_one on
  # auditions.voice_id, which nulled voice_id on the previous audition every time a new one was
  # assigned, so back/forward had no history to walk.
  belongs_to :current_audition, class_name: "Audition", optional: true
  has_one :previous_audition, **{class_name: "Audition"}
  has_one :next_audition, **{class_name: "Audition"}

  # Picks a random window of DURATION_IN_SLICES onsets from a random track in track_ids that has
  # enough onsets, and makes it the current audition. Returns the audition, or nil if no track fits.
  def random_audition!(track_ids)
    # Pick the id first: sorting whole rows (onset_times, mp3 tags) by RANDOM() takes ~250 ms.
    track_id = Track.where(id: track_ids)
                    .where("onset_count > ?", DURATION_IN_SLICES)
                    .order(Arel.sql("RANDOM()"))
                    .pick(:id)
    return nil unless track_id

    track = Track.find(track_id)

    onsets = track.onset_times
    start_index = rand(0..(onsets.size - 1 - DURATION_IN_SLICES))
    stop_index = start_index + DURATION_IN_SLICES
    audition = auditions.create!(
      track: track,
      start_onset_index: start_index,
      stop_onset_index: stop_index,
      start_onset_time: onsets[start_index],
      stop_onset_time: onsets[stop_index]
    )
    update!(current_audition: audition)
    audition
  end

  # Moves the current audition's start and stop by whole onsets. Returns false (and changes
  # nothing) if the result would leave the track or have no length.
  def move_window!(start_delta, stop_delta)
    audition = current_audition
    return false unless audition&.track

    onsets = audition.track.onset_times
    start_index = audition.start_onset_index + start_delta
    stop_index = audition.stop_onset_index + stop_delta
    return false if start_index.negative? || stop_index > onsets.size - 1 || start_index >= stop_index

    audition.update!(
      start_onset_index: start_index,
      stop_onset_index: stop_index,
      start_onset_time: onsets[start_index],
      stop_onset_time: onsets[stop_index]
    )
  end

  # Moves the current audition's start time by milliseconds, keeping the stop where it is.
  def nudge_start!(milliseconds)
    audition = current_audition
    return false unless audition

    start = audition.start_onset_time.to_d + (milliseconds.to_d / 1000)
    return false if start.negative? || start >= audition.stop_onset_time.to_d - BigDecimal("0.01")

    audition.update!(start_onset_time: format("%.6f", start))
  end

  # Makes the previous (:back) or next (:forward) audition of this voice current.
  def step_history!(direction)
    return false unless current_audition

    scope = auditions.where.not(id: current_audition.id)
    target =
      if direction == :back
        scope.where("created_at <= ?", current_audition.created_at).order(created_at: :desc, id: :desc).first
      else
        scope.where("created_at >= ?", current_audition.created_at).order(created_at: :asc, id: :asc).first
      end
    return false unless target

    update!(current_audition: target)
  end
end
