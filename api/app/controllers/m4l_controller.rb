# Endpoints for the thin Max for Live device (m4l/JampleThin.maxpat).
#
#   GET /m4l/<command>/<voice id>
#
# Every command replies with Slice#reply: {"load": ["replace", "<Mac path>.wav"], "label": "..."},
# or just {"label": "..."} when there is nothing new to load. Always HTTP 200, so the device
# needs no error handling: it passes `load` to buffer~ and `label` to a comment.
#
# A device sends "current" once its voice id is settled. A new device (or a duplicate that rolled
# a new id) has no audition yet, so its first "current" loads a random slice, as if RND was pressed.
class M4lController < ApplicationController
  NUDGE_MS = 3

  WINDOW_MOVES = {
    "earlier" => [-1, -1],
    "later"   => [1, 1],
    "grow"    => [0, 1],
    "shrink"  => [0, -1]
  }.freeze

  COMMANDS = (%w[random current back forward nudge_earlier nudge_later keep] + WINDOW_MOVES.keys).freeze

  def command
    command = params[:command].to_s
    voice = Voice.find_or_create_by!(max_for_live_voice_id: params[:voice].to_s)
    render json: run(command, voice)
  rescue SliceRenderer::Error, ActiveRecord::ActiveRecordError => e
    Rails.logger.error("m4l #{params[:command]} failed: #{e.class}: #{e.message}")
    render json: Slice.message("error: #{e.message.truncate(120)}")
  end

  private

  def run(command, voice)
    case command
    when "random"
      return no_usable_track unless voice.random_audition!(filter_track_ids)
    when "current"
      return no_usable_track if voice.current_audition.nil? && !voice.random_audition!(filter_track_ids)
    when "back", "forward"
      return Slice.message("no #{command == 'back' ? 'earlier' : 'later'} audition") unless voice.step_history!(command.to_sym)
    when *WINDOW_MOVES.keys
      return Slice.message("can't #{command}: end of track") unless voice.move_window!(*WINDOW_MOVES[command])
    when "nudge_earlier", "nudge_later"
      ms = command == "nudge_later" ? NUDGE_MS : -NUDGE_MS
      return Slice.message("can't nudge further") unless voice.nudge_start!(ms)
    when "keep"
      return Slice.new(voice).keep
    else
      return Slice.message("unknown command: #{command} (use #{COMMANDS.join(', ')})")
    end
    Slice.new(voice.reload).reply
  end

  def no_usable_track
    Slice.message("no track in the current filter has enough onsets")
  end

  # With no filter set, every track (Voice#random_audition! keeps those with enough onsets).
  # Not get_current_filter_set: it plucks every id in the library, and its
  # omit_empty_onsets compares every onset array; together about 0.3 s per press.
  def filter_track_ids
    return Track.select(:id) if CurrentPatch.last&.subset_search_string.blank?

    CurrentPatch.get_current_filter_set
  end
end
