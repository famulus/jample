require "test_helper"

class SliceRendererTest < ActiveSupport::TestCase
  FILES = Rails.root.join("test/fixtures/files")

  setup { @dir = Dir.mktmpdir("slices") }
  teardown { FileUtils.rm_rf(@dir) }

  # The test reads and writes WAVs itself rather than with ffprobe or extra ffmpeg formats, so
  # it passes with the minimal ffmpeg the Mac app bundles (see macapp/build-runtime.sh).
  def probe(path)
    wav = read_wav(path)
    { "codec_name" => (wav[:format] == 1 && wav[:bits] == 16 ? "pcm_s16le" : "other"),
      "channels" => wav[:channels], "sample_rate" => wav[:rate].to_s,
      "duration" => wav[:samples].size.to_f / wav[:channels] / wav[:rate] }
  end

  # A canonical PCM WAV: the fmt chunk, then data (other chunks, like ffmpeg's LIST, are skipped).
  def read_wav(path)
    data = File.binread(path)
    raise "not a WAV: #{path}" unless data[0, 4] == "RIFF" && data[8, 4] == "WAVE"

    wav = {}
    pos = 12
    while pos + 8 <= data.bytesize
      id, size = data[pos, 8].unpack("a4V")
      body = data[pos + 8, size]
      case id
      when "fmt " then wav[:format], wav[:channels], wav[:rate], _, _, wav[:bits] = body.unpack("vvVVvv")
      when "data" then wav[:samples] = body.unpack("s<*")
      end
      pos += 8 + size + (size % 2)
    end
    wav
  end

  def write_wav(path, samples, rate:)
    data = samples.pack("s<*")
    File.binwrite(path, ["RIFF", 36 + data.bytesize, "WAVE", "fmt ", 16, 1, 1, rate, rate * 2, 2, 16,
                         "data", data.bytesize].pack("a4Va4a4VvvVVvva4V") + data)
  end

  def render(name, start: 10.0, duration: 1.2)
    out = File.join(@dir, "#{name.parameterize}.wav")
    SliceRenderer.render(source: FILES.join(name).to_s, start: start, duration: duration, out: out)
  end

  test "renders a stereo 16-bit WAV of the requested length" do
    info = probe(render("Boards of Canada - 23 - Magic Window.mp3"))
    assert_equal "pcm_s16le", info["codec_name"]
    assert_equal 2, info["channels"]
    assert_in_delta 1.2, info["duration"], 0.01
  end

  test "keeps the source sample rate" do
    assert_equal "44100", probe(render("Boards of Canada - 23 - Magic Window.mp3"))["sample_rate"]
    assert_equal "48000", probe(render("02.12. \"Hell Drivers\".mp3"))["sample_rate"]
    assert_equal "96000", probe(render("03. I Dreamed I Saw St. Augustine.flac"))["sample_rate"]
  end

  test "handles file names with shell metacharacters" do
    ["01 Palace [A$AP Rocky].mp3", "16 I`ve Been Away.mp3"].each do |name|
      assert File.size?(render(name)), name
    end
  end

  test "fades the first and last samples to silence" do
    # A loud constant tone, so any cut without a fade starts and ends far from zero.
    tone = File.join(@dir, "tone.wav")
    write_wav(tone, (0...88_200).map { |i| (30_000 * Math.sin(2 * Math::PI * 50 * i / 44_100.0)).round },
              rate: 44_100)
    path = SliceRenderer.render(source: tone, start: 0.505, duration: 0.5, out: File.join(@dir, "cut.wav"))
    samples = read_wav(path)[:samples]
    assert samples.first(2).all? { |s| s.abs < 1000 }, "start not faded: #{samples.first(2)}"
    assert samples.last(2).all? { |s| s.abs < 1000 }, "end not faded: #{samples.last(2)}"
    assert_operator samples.map(&:abs).max, :>, 10_000, "tone should be loud between the fades"
  end

  test "fade never exceeds half of a very short slice" do
    assert_match(/d=0\.001000/, SliceRenderer.fade_filter(0.002))
    assert_match(/afade=t=in:st=0:d=0\.003000/, SliceRenderer.fade_filter(1))
  end

  test "raises for a missing file or a non-positive duration" do
    assert_raises(SliceRenderer::Error) { render("nope.mp3") }
    assert_raises(SliceRenderer::Error) { render("16 I`ve Been Away.mp3", duration: 0) }
  end

  test "leaves no temp files behind" do
    render("16 I`ve Been Away.mp3")
    assert_equal ["16-i-ve-been-away-mp3.wav"], Dir.children(@dir)
  end
end
