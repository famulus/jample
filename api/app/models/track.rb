require "open3"

class Track  < ApplicationRecord
  # Text search over the mp3 tags (a JSON object). Every word must appear, in any order and any
  # (ASCII) case, as part of a tag: "funk band" matches artist "Funk Band" and "Funky Bandits".
  # (Under Postgres this was pg_search's full-text search, which matched whole words only.)
  scope :mp3_search, ->(text) {
    text.to_s.split.reduce(all) do |scope, word|
      scope.where("tracks.mp3_tag LIKE ? ESCAPE '\\'", "%#{sanitize_sql_like(word)}%")
    end
  }

  # Tracks deleted from the web UI keep their row (see deleted_at) but are never searched,
  # sampled or listed.
  scope :kept, -> { where(deleted_at: nil) }

  # Marks the tracks as deleted. Returns how many were marked. Nothing is removed from disk.
  def self.soft_delete(ids)
    kept.where(id: ids).update_all(deleted_at: Time.current, updated_at: Time.current)
  end

  # onset_times is a JSON array; Rails writes an empty one as '[]'.
  scope :omit_empty_onsets, -> {
    kept.
    where("onset_times != '[]' ").
    # where(track_missing: false)
    where("onset_count > ?", 20).
    where("onset_count IS NOT NULL")

  }
# Track.omit_empty_onsets

  # A search like "~120BPM" (any case, spaces allowed: "~ 120 bpm") asks for tracks near that
  # tempo. Variance is a percentage of the target, from JAMPLE_BPM_VARIANCE (default 2), so
  # "~120BPM" matches 117.6 to 122.4 BPM. Tracks with no clear beat have a nil bpm and never match.
  BPM_QUERY = /~\s*(\d+(?:\.\d+)?)\s*bpm\b/i
  DEFAULT_BPM_VARIANCE = 2.0

  scope :near_bpm, ->(target, variance_percent = Track.bpm_variance_percent) {
    target = target.to_f
    delta = target * variance_percent.to_f / 100.0
    where(bpm: (target - delta)..(target + delta))
  }

  # Read on every search so a changed ENV doesn't need a code reload. Falls back to the default
  # when the variable is unset, blank, not a number, or negative.
  def self.bpm_variance_percent
    value = Float(ENV["JAMPLE_BPM_VARIANCE"].to_s.strip, exception: false)
    value && value >= 0 ? value : DEFAULT_BPM_VARIANCE
  end

  # Splits a search string into its "~120BPM" target and the rest of the text.
  # Returns [target BPM or nil, remaining text], e.g. "funk ~120bpm" => [120.0, "funk"].
  def self.parse_bpm_query(text)
    text = text.to_s
    match = BPM_QUERY.match(text)
    return [nil, text.strip] unless match

    [match[1].to_f, text.sub(BPM_QUERY, " ").squish]
  end

  def self.import_tracks
    # Same set as `find MUSIC_DIR -name *.mp3`: case-sensitive (Linux), but Dir.glob also skips
    # dotfiles and hidden folders (e.g. macOS "._" resource forks). `base:` keeps glob
    # characters in MUSIC_DIR itself from being interpreted. On a case-insensitive disk (macOS)
    # Dir.glob also matches ".MP3", so the extension is checked again to keep the same set.
    raise "MUSIC_DIR is not set" if MUSIC_DIR.blank?
    tracks_array = Dir.glob("**/*.mp3", base: MUSIC_DIR)
                      .select { |relative| relative.end_with?(".mp3") }
                      .map { |relative| File.join(MUSIC_DIR, relative) }

    database_tracks  = Track.pluck :path_and_file

    new_tracks = ( tracks_array - database_tracks )

    puts "#{tracks_array.size} tracks to check"

    new_tracks.each do |track_path|
      begin
        next if track_path.include?('pure_data/tmp/patch') # don't ingest the temporary files
        unless File.exist?(track_path)
          message = "Skipping #{track_path}: file disappeared during import"
          puts message
          Rails.logger.warn(message)
          next
        end
        file_contents_hash = Digest::MD5.file(track_path).hexdigest # hash the file contents, like a fingerprint

        track = Track.where(file_contents_hash: file_contents_hash).first_or_initialize
        if track.new_record?
          puts "track_path:#{track_path.to_s}"
          track.path_and_file = track_path
          track.save
          track.mp3_data
          track.detect_onset
          track.detect_tempo
          track.save

        else
          puts "re-attaching:#{track_path}"
          track.path_and_file = track_path
          track.track_missing = false
        end
        track.save
      rescue => e
        message = "ERROR importing #{track_path}: #{e.class}: #{e.message}"
        puts message
        Rails.logger.error(message)
      end
    end
  end





  def self.import_track(file)
    file_contents_hash = Digest::MD5.file(file).hexdigest
    track = Track.where(file_contents_hash: file_contents_hash).first_or_initialize
    puts  "\n\n"
    puts  track.id
    puts  "\n\n"
    escaped_file = Shellwords.escape(file)
    new_file = escaped_file.gsub('wav', 'mp3')
    convert_command = "ffmpeg -y -i #{escaped_file} #{new_file}"
    `#{convert_command}`
    track.path_and_file = new_file
    track.detect_onset
    track.detect_tempo
    track.mp3_data
    track.save
    return track
  end




  def number_of_slices
    self.onset_count
  end


  # Runs aubioonset on the file and stores the onset times.
  # onset_count is nil when the file couldn't be analysed, 0 when it's silent.
  def detect_onset
    return unless onset_times.blank?

    output = run_aubio("aubioonset", "-i", path_and_file.to_s)
    self.onset_times = output ? output.split("\n") : []
    self.onset_count = output ? onset_times.size : nil
    save
  end

  # Tempos outside this range are folded by octaves into it (see Track.bpm_from_beats).
  BPM_RANGE = (70.0...180.0)
  MIN_BEATS_FOR_BPM = 8
  # Below this aubio's beat grid is a guess: on audio with no pulse at all it still returns
  # beats at a default tempo near 120 BPM, with confidence near 0 (0.04 on the ambient fixture).
  # Real mixes with a clear beat often score only 0.1-0.2, so this only catches the extreme case.
  MIN_TEMPO_CONFIDENCE = 0.07
  # Free-time music (rubato, free jazz, ambient) gives a beat grid whose local tempo drifts.
  # bpm_from_beats measures the tempo in windows of TEMPO_WINDOW gaps and returns nil when
  # their coefficient of variation is above this. On the sample library, steady songs were
  # under 0.1 and free-time takes 0.15-0.3.
  MAX_TEMPO_DRIFT = 0.15
  TEMPO_WINDOW = 16
  TEMPO_SCRIPT = Rails.root.join("script", "aubio_tempo.py").to_s
  # A second guard for the same case: with no clear pulse the gaps between beats wander. Below
  # this share of gaps agreeing with the median, bpm_from_beats returns nil.
  MIN_STEADY_FRACTION = 0.5

  # Runs aubio's beat tracker (Track.tempo_command, the same tracker as aubiotrack) and stores
  # the beat times, aubio's confidence and the tempo the beats imply.
  # beat_times is nil until the track has been analysed, and [] when the analysis failed.
  # bpm is nil when the analysis failed, found too few beats, or wasn't confident.
  def detect_tempo
    return unless beat_times.nil?

    result = parse_tempo_output(run_aubio(*Track.tempo_command, path_and_file.to_s, label: "aubio_tempo"))
    self.beat_times = result ? result["beats"] : []
    self.tempo_confidence = result&.dig("confidence")
    self.bpm = Track.bpm_from_beats(beat_times) if confident_tempo?
    save
  end

  # The beat tracker to run, as argv without the file path. JAMPLE_TEMPO_CMD names the
  # tools/jample_tempo binary (the native Mac app sets it, having no Python); otherwise the
  # Python script, as in the Docker images. Both print the same JSON.
  def self.tempo_command
    cmd = ENV["JAMPLE_TEMPO_CMD"].to_s.strip
    cmd.empty? ? ["python3", TEMPO_SCRIPT] : [cmd]
  end

  def confident_tempo?
    tempo_confidence.to_f >= MIN_TEMPO_CONFIDENCE
  end

  # The tempo implied by a list of beat times (seconds, as strings or numbers), or nil.
  # Uses the mean of the gaps between beats, keeping only gaps within 10% of the median so a
  # missed or doubled beat doesn't skew it. aubio sometimes locks on to half or double the real
  # tempo, so the result is folded by octaves into BPM_RANGE; that fixes 60-for-120 but can't
  # tell a real 174 from a detected 87. Returns nil when the beats are too irregular to trust
  # (see MIN_STEADY_FRACTION) or the tempo drifts (see MAX_TEMPO_DRIFT).
  def self.bpm_from_beats(times)
    times = times.map(&:to_f)
    return nil if times.size < MIN_BEATS_FOR_BPM

    gaps = times.each_cons(2).map { |a, b| b - a }.select(&:positive?)
    return nil if gaps.empty?

    median = gaps.sort[gaps.size / 2]
    steady = gaps.select { |g| (g - median).abs <= median * 0.1 }
    return nil if steady.size < gaps.size * MIN_STEADY_FRACTION

    return nil if tempo_drift(gaps) > MAX_TEMPO_DRIFT

    fold_bpm(60.0 / (steady.sum / steady.size)).round(1)
  end

  # How much the local tempo wanders: the coefficient of variation of the tempo in consecutive
  # windows of TEMPO_WINDOW gaps. Each window is folded into BPM_RANGE first, so a tracker that
  # flips between a tempo and its double partway through a song doesn't count as drift.
  # 0 when there are fewer than two windows.
  def self.tempo_drift(gaps)
    windows = gaps.each_slice(TEMPO_WINDOW).select { |w| w.size == TEMPO_WINDOW }
    return 0.0 if windows.size < 2

    tempos = windows.map { |w| fold_bpm(60.0 / w.sort[w.size / 2]) }
    mean = tempos.sum / tempos.size
    Math.sqrt(tempos.sum { |t| (t - mean)**2 } / tempos.size) / mean
  end

  def self.fold_bpm(bpm)
    bpm *= 2 while bpm < BPM_RANGE.begin
    bpm /= 2 while bpm >= BPM_RANGE.end
    bpm
  end

  # Runs an aubio command without a shell, so paths with $, ` or " pass through untouched.
  # Returns stdout, or nil (and logs the error) if the command fails.
  # label names the tool in the log (defaults to the command).
  def run_aubio(*argv, label: argv.first)
    out, err, status = Open3.capture3(*argv)
    return out if status.success?

    Rails.logger.error("#{label} failed for #{path_and_file}: #{err.lines.last&.strip}")
    nil
  rescue SystemCallError => e
    Rails.logger.error("#{label} failed for #{path_and_file}: #{e.message}")
    nil
  end

  def parse_tempo_output(output)
    return nil unless output

    JSON.parse(output)
  rescue JSON::ParserError => e
    Rails.logger.error("aubio_tempo returned bad output for #{path_and_file}: #{e.message}")
    nil
  end


  def track_name
    path_and_file.split('/').last
  end

  def escaped_path_and_file
    Shellwords.escape(path_and_file)
  end

  # The track's path on the Mac, formatted for a Max message (see Track.max_escape).
  def native_path_name
    Track.max_escape(Track.host_path(path_and_file))
  end

  # A path under music_dir (the library as Rails sees it) rewritten to the same file under
  # host_music_dir (as the Mac sees it). In Docker these differ; in the native Mac app they are
  # the same folder and the path comes back unchanged.
  def self.host_path(path, music_dir: MUSIC_DIR, host_music_dir: HOST_MUSIC_DIR)
    path.sub(/\A#{Regexp.escape(music_dir.to_s)}/) { host_music_dir.to_s }
  end

  # Paths sent to Max are not shell commands, so Shellwords.escape is wrong there: Max turns
  # "\ " back into a space but keeps the backslash in "\(", "\'", "\[" and so on, and the
  # file isn't found. Only escape what Max itself treats as a separator.
  def self.max_escape(path)
    path.to_s.gsub(/([ ,;])/) { "\\#{$1}" }
  end

  def track_name_pretty
    track_name.gsub('_', ' ')
  end

  def mp3_data
      mp3_data = Mp3Info.open(self.path_and_file)
      self.mp3_data_string = mp3_data.to_s
      mp3_tag = ActiveSupport::HashWithIndifferentAccess.new(mp3_data.tag)
      self.mp3_tag = mp3_tag
      self.title = mp3_tag[:title]
      self.artist = mp3_tag[:artist]
      self.album = mp3_tag[:album]
      self.year = mp3_tag[:year]
      self.genre_s = mp3_tag[:genre_s]
      self.tracknum = mp3_tag[:tracknum]

      self.save
      return mp3_data
  end


end
