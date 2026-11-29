require "test_helper"
require "open3"

class SliceRendererTest < ActiveSupport::TestCase
  FILES = Rails.root.join("test/fixtures/files")

  setup { @dir = Dir.mktmpdir("slices") }
  teardown { FileUtils.rm_rf(@dir) }

  def probe(path)
    out, = Open3.capture3("ffprobe", "-v", "error", "-select_streams", "a:0",
                          "-show_entries", "stream=sample_rate,channels,codec_name:format=duration",
                          "-of", "json", path)
    json = JSON.parse(out)
    json["streams"].first.merge("duration" => json["format"]["duration"].to_f)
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
    Open3.capture2("ffmpeg", "-v", "error", "-f", "lavfi", "-i", "sine=frequency=50:sample_rate=44100:duration=2",
                   "-af", "volume=20dB", tone)
    path = SliceRenderer.render(source: tone, start: 0.505, duration: 0.5, out: File.join(@dir, "cut.wav"))
    pcm, = Open3.capture2("ffmpeg", "-v", "error", "-i", path, "-f", "s16le", "-", binmode: true)
    samples = pcm.unpack("s<*")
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
