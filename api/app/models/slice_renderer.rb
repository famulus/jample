require "open3"
require "fileutils"

# Cuts a window out of an audio file into a stereo 16-bit WAV with ffmpeg.
#
# The source's own sample rate is kept (no resampling), so the file behaves exactly like the
# old `buffer~ read` of the whole track did, whatever rate Live is running at.
# A short fade in and out stops clicks at the cut points.
class SliceRenderer
  FADE_SECONDS = 0.003

  class Error < StandardError; end

  # start and duration are in seconds. Writes to a temp file and renames it into place, so
  # Max never sees a half-written file. Returns out.
  def self.render(source:, start:, duration:, out:)
    start = start.to_d
    duration = duration.to_d
    raise Error, "duration must be positive (got #{duration})" unless duration.positive?
    raise Error, "source not found: #{source}" unless File.exist?(source.to_s)

    FileUtils.mkdir_p(File.dirname(out))
    tmp = "#{out}.#{Process.pid}.tmp.wav"
    argv = [
      "ffmpeg", "-v", "error", "-nostdin", "-y",
      "-ss", format("%.6f", start), "-t", format("%.6f", duration),
      "-i", source.to_s,
      "-af", fade_filter(duration),
      "-ac", "2", "-c:a", "pcm_s16le",
      tmp
    ]
    _out, err, status = Open3.capture3(*argv)
    unless status.success? && File.size?(tmp)
      FileUtils.rm_f(tmp)
      raise Error, "ffmpeg failed for #{source}: #{err.lines.last&.strip}"
    end
    File.rename(tmp, out)
    out
  end

  def self.fade_filter(duration)
    fade = [FADE_SECONDS, duration.to_f / 2].min
    out_start = [duration.to_f - fade, 0].max
    format("afade=t=in:st=0:d=%.6f,afade=t=out:st=%.6f:d=%.6f", fade, out_start, fade)
  end
end
