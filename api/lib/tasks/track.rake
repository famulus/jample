task :import_tracks => :environment do
  Track.import_tracks
end


task :init => :environment do
     
   CurrentPatch.create 
  # CurrentPatch.init
end


task :reset => :environment do
  # FileUtils.mkpath( PATCH_DIRECTORY)
  Track.destroy_all
  Audition.destroy_all
  Voice.destroy_all
  CurrentPatch.init
end

namespace :tracks do
  # Backfills beat_times and bpm for tracks imported before tempo detection existed.
  # Safe to stop and re-run: it only picks up tracks that haven't been analysed yet.
  # Limit a run with LIMIT=100.
  desc "Detect beats and BPM for tracks that don't have them yet"
  task detect_tempo: :environment do
    scope = Track.where(beat_times: nil).where(track_missing: [false, nil])
    scope = scope.limit(ENV["LIMIT"].to_i) if ENV["LIMIT"].present?
    total = scope.count
    done = 0
    found = 0
    puts "#{total} tracks to analyse"

    scope.find_each(batch_size: 200) do |track|
      begin
        track.detect_tempo
        found += 1 if track.bpm
      rescue => e
        Rails.logger.error("detect_tempo failed for #{track.path_and_file}: #{e.class}: #{e.message}")
      end
      done += 1
      puts "#{done}/#{total} (#{found} with a BPM)" if (done % 100).zero? || done == total
    end
  end

  # Re-applies Track::MIN_TEMPO_CONFIDENCE to tracks already analysed, from their stored beats
  # and confidence, without running aubio again. Run it after changing the threshold.
  desc "Recompute bpm from stored beats and confidence"
  task rescore_tempo: :environment do
    cleared = kept = 0
    Track.where.not(beat_times: nil).where.not(tempo_confidence: nil).find_each do |track|
      bpm = track.confident_tempo? ? Track.bpm_from_beats(track.beat_times) : nil
      bpm.nil? ? cleared += 1 : kept += 1
      track.update_columns(bpm: bpm) if track.bpm != bpm
    end
    puts "#{kept} tracks with a BPM, #{cleared} without"
  end
end
