require "../spec_helper"

describe Termisu::Graphics::Protocol do
  kitty = {"TERM" => "xterm-kitty", "KITTY_WINDOW_ID" => "1"}
  wezterm = {"TERM" => "xterm-256color", "TERM_PROGRAM" => "WezTerm", "WEZTERM_PANE" => "0"}

  it "requires corroborating passive hints" do
    Termisu::Graphics::Protocol.resolve(env: kitty).should eq(Termisu::Graphics::Protocol::Kitty)
    Termisu::Graphics::Protocol.resolve(env: wezterm).should eq(Termisu::Graphics::Protocol::Sixel)
    [{} of String => String, {"TERM" => "xterm-kitty"}, {"TERM" => "wezterm"},
     kitty.merge({"KITTY_WINDOW_ID" => ""}), wezterm.merge({"WEZTERM_PANE" => "-1"}),
     kitty.merge({"TERM" => "unknown"})].each do |env|
      Termisu::Graphics::Protocol.resolve(env: env).should eq(Termisu::Graphics::Protocol::Text)
    end
  end

  it "defaults to text through multiplexers even with inherited hints" do
    [kitty, wezterm].each do |env|
      [{"TMUX" => "1"}, {"STY" => "1"}, {"ZELLIJ" => "1"},
       {"TERM" => "screen-256color"}, {"TERM" => "tmux-256color"}].each do |mux|
        Termisu::Graphics::Protocol.resolve(env: env.merge(mux)).should eq(Termisu::Graphics::Protocol::Text)
      end
    end
  end

  it "honors explicit choices including text" do
    Termisu::Graphics::Protocol.resolve(:text, kitty).should eq(Termisu::Graphics::Protocol::Text)
    Termisu::Graphics::Protocol.values.each do |protocol|
      Termisu::Graphics::Protocol.resolve(protocol, {"TMUX" => "1"}).should eq(protocol)
    end
  end
end

describe Termisu::Graphics::Image do
  it "owns a read-only copy of packed RGB bytes" do
    bytes = Bytes[0, 128, 255]
    image = Termisu::Graphics::Image.new(1, 1, bytes)
    bytes.fill(42_u8)
    image.rgb.should eq(Bytes[0, 128, 255])
    expect_raises(Exception, "Can't write to read-only Slice") { image.rgb[0] = 1_u8 }
  end

  it "bounds dimensions before multiplication and limits total pixels" do
    [Int32::MIN, -1, 0, 4097, Int32::MAX].each do |size|
      expect_raises(ArgumentError, /dimensions/) { Termisu::Graphics::Image.new(size, 2, Bytes.empty) }
      expect_raises(ArgumentError, /dimensions/) { Termisu::Graphics::Image.new(2, size, Bytes.empty) }
    end
    expect_raises(ArgumentError, /pixels/) { Termisu::Graphics::Image.new(4096, 1025, Bytes.empty) }
    image = Termisu::Graphics::Image.new(4096, 1024, Bytes.new(4096 * 1024 * 3))
    {image.width, image.height}.should eq({4096, 1024})
  end

  it "rejects truncated or padded input" do
    [5, 7].each do |size|
      expect_raises(ArgumentError, /6 RGB bytes/) { Termisu::Graphics::Image.new(2, 1, Bytes.new(size)) }
    end
  end

  it "samples bounded ASCII rows without emitting raw controls or upscaling" do
    image = Termisu::Graphics::Image.new(2, 2, Bytes[0, 0, 0, 255, 255, 255, 27, 27, 27, 0, 255, 0])
    lines = [] of String
    image.each_text_row(Int32::MAX, Int32::MAX) { |line| lines << line }
    lines.should eq([" @", ".+"])
    lines.clear
    image.each_text_row(1, 2) { |line| lines << line }
    image.each_text_row(2, 1) { |line| lines << line }
    image.each_text_row(0, 1) { fail "empty viewport" }
    image.each_text_row(1, -1) { fail "empty viewport" }
    lines.should eq([" ", ".", " @"])
  end
end
