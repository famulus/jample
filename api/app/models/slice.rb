require "fileutils"

# The rendered WAV for a voice's current audition, and the reply the Max for Live device gets.
#
# The device only does `buffer~ <load...>`, so the reply carries a ready-made Max message:
#   {"load": ["replace", "/Users/.../public/slices/<voice>/<file>.wav"], "label": "Artist - Title ..."}
# When there is nothing to load, the reply has only a label saying why. `keep` adds
#   "reveal": "<Mac path of the kept file>"
class Slice
  KEEP_PER_VOICE = 50

  # Where slices are written inside the container, and the same folder as the Mac sees it.
  # Tests point these at temp folders.
  class_attribute :root, default: SLICE_DIR
  class_attribute :host_root, default: HOST_SLICE_DIR
  class_attribute :keep_root, default: KEEP_DIR
  class_attribute :host_keep_root, default: HOST_KEEP_DIR

  attr_reader :voice, :audition

  def initialize(voice)
    @voice = voice
    @audition = voice.current_audition
  end

  def self.message(label)
    { label: label }
  end

  # Renders the WAV if needed and returns the reply for Max.
  def reply
    return Slice.message("no slice yet: press random") unless audition&.track
    return Slice.message("HOST_APP_DIR is not set in api/.env") if host_root.blank?

    render
    { load: ["replace", host_path], label: label }
  end

  def render
    return path if File.exist?(path)

    SliceRenderer.render(source: audition.track.path_and_file, start: start_seconds,
                         duration: duration_seconds, out: path)
    prune
    path
  end

  # Copies the slice into keep_root with a readable name. Returns the reply for Max: a label,
  # plus `reveal`, the kept file's Mac path, which the device shows in Finder.
  def keep
    return Slice.message("no slice yet: press random") unless audition&.track
    return Slice.message("KEEP_DIR is not set") if keep_root.blank?

    render
    FileUtils.mkdir_p(keep_root)
    name = "#{sanitize(track_name)} #{format('%.3f', start_seconds)}s.wav"
    FileUtils.cp(path, File.join(keep_root, name))
    reply = { label: "kept: #{name}" }
    reply[:reveal] = File.join(host_keep_root, name) if host_keep_root.present?
    reply
  end

  # The file name changes whenever the window does, so Max always reads a fresh file.
  def filename
    "a#{audition.id}_#{ms(start_seconds)}_#{ms(duration_seconds)}.wav"
  end

  def path
    File.join(root, voice_folder, filename)
  end

  # Rails picks every part of this path (no spaces or special characters below host_root), so
  # it needs no escaping in a Max message.
  def host_path
    File.join(host_root, voice_folder, filename)
  end

  def label
    "#{track_name} | onsets #{audition.start_onset_index}-#{audition.stop_onset_index}"
  end

  def start_seconds
    audition.start_onset_time.to_d
  end

  def duration_seconds
    audition.stop_onset_time.to_d - start_seconds
  end

  private

  def voice_folder
    voice.max_for_live_voice_id.to_s.gsub(/[^A-Za-z0-9_-]/, "_")
  end

  def track_name
    track = audition.track
    [track.artist, track.title].compact_blank.join(" - ").presence || track.track_name
  end

  def ms(seconds)
    (seconds * 1000).round.to_i
  end

  def sanitize(name)
    name.gsub(%r{[/:\\\x00-\x1f]}, "_").strip.first(150)
  end

  # Keeps the newest KEEP_PER_VOICE files in this voice's folder.
  def prune
    files = Dir.glob(File.join(root, voice_folder, "*.wav")).sort_by { |f| -File.mtime(f).to_f }
    files.drop(KEEP_PER_VOICE).each { |f| FileUtils.rm_f(f) }
  end
end
