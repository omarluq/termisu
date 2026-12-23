require "../spec_helper"

describe Termisu::ColorDepth do
  it "resolves passive hints conservatively" do
    depth = Termisu::ColorDepth
    missing = {{ flag?(:win32) }} ? Termisu::ColorDepth::ANSI256 : Termisu::ColorDepth::ANSI8
    depth.detect(nil, nil).should eq(missing)
    depth.detect("", "truecolor").should eq(Termisu::ColorDepth::ANSI8)
    depth.detect("unknown", nil).should eq(Termisu::ColorDepth::ANSI8)
    depth.detect("linux", "truecolor").should eq(Termisu::ColorDepth::ANSI8)
    depth.detect("dumb", "24bit").should eq(Termisu::ColorDepth::ANSI8)
    depth.detect("tmux-256color", "truecolor").should eq(Termisu::ColorDepth::ANSI256)
    depth.detect("screen-256color", "24bit").should eq(Termisu::ColorDepth::ANSI256)
    depth.detect("xterm-256color", "invalid").should eq(Termisu::ColorDepth::ANSI256)
    depth.detect("xterm-direct", nil).should eq(Termisu::ColorDepth::RGB)
    depth.detect("xterm-256color", "TRUECOLOR").should eq(Termisu::ColorDepth::RGB)
    depth.detect("xterm", "24bit").should eq(Termisu::ColorDepth::RGB)
  end

  it "samples the environment per assignment, not per TERM or frame" do
    term, hint = ENV["TERM"]?, ENV["COLORTERM"]?
    ENV["TERM"] = "xterm-256color"
    ENV.delete("COLORTERM")
    first = CaptureTerminal.new
    first.color_depth.should eq(Termisu::ColorDepth::RGB)
    first.color_depth = :auto
    ENV["COLORTERM"] = "truecolor"
    second = CaptureTerminal.new
    second.color_depth = :auto
    first.color_depth.should eq(Termisu::ColorDepth::ANSI256)
    second.color_depth.should eq(Termisu::ColorDepth::RGB)
    second.color_depth = :ansi8
    second.color_depth.should eq(Termisu::ColorDepth::ANSI8)
    first.color_depth = :auto
    first.color_depth.should eq(Termisu::ColorDepth::RGB)
  ensure
    ENV["TERM"], ENV["COLORTERM"] = term, hint
    first.try &.close
    second.try &.close
  end

  it "shares physical colors across combined and granular writes and resets" do
    terminal = CaptureTerminal.new
    terminal.color_depth = :ansi256
    terminal.reset_attributes
    terminal.clear_captured
    orange = Termisu::Color.rgb(255, 128, 0)
    similar = Termisu::Color.rgb(254, 128, 0)
    none = Termisu::Attribute::None
    terminal.apply_sgr(orange, orange, none, nil, nil, none)
    terminal.apply_sgr(similar, similar, none, orange, orange, none)
    terminal.foreground = similar
    terminal.background = similar
    terminal.output.should eq("\e[38;5;208;48;5;208m")
    terminal.reset_attributes
    terminal.clear_captured
    terminal.foreground = orange
    terminal.background = orange
    terminal.apply_sgr(similar, similar, none, nil, nil, none)
    terminal.foreground = Termisu::Color.default
    terminal.background = Termisu::Color.default
    terminal.output.should eq("\e[38;5;208m\e[48;5;208m\e[39m\e[49m")
  ensure
    terminal.try &.close
  end

  it "uses exact cube endpoints for RGB black and white without changing manual conversion" do
    terminal = CaptureTerminal.new
    terminal.color_depth = :ansi256
    terminal.reset_attributes
    terminal.clear_captured
    black = Termisu::Color.rgb(0, 0, 0)
    white = Termisu::Color.rgb(255, 255, 255)
    none = Termisu::Attribute::None
    terminal.apply_sgr(black, white, none, nil, nil, none)
    terminal.foreground = Termisu::Color.ansi256(16)
    terminal.background = Termisu::Color.ansi256(231)
    terminal.output.should eq("\e[38;5;16;48;5;231m")
    black.to_ansi256.index.should eq(232)
    white.to_ansi256.index.should eq(255)
  ensure
    terminal.try &.close
  end

  it "preserves ANSI-256 default resets at an ANSI-8 ceiling" do
    terminal = CaptureTerminal.new
    terminal.color_depth = :ansi8
    terminal.reset_attributes
    terminal.clear_captured
    default = Termisu::Color.ansi256(-1)
    none = Termisu::Attribute::None
    terminal.apply_sgr(default, default, none, nil, nil, none)
    terminal.foreground = default
    terminal.background = default
    terminal.output.should eq("\e[39;49m")
  ensure
    terminal.try &.close
  end

  it "keeps the eight shared palette indices and caches their basic equivalents" do
    terminal = CaptureTerminal.new
    terminal.color_depth = :ansi8
    terminal.reset_attributes
    8.times do |index|
      terminal.clear_captured
      terminal.foreground = Termisu::Color.ansi256(index)
      terminal.foreground = Termisu::Color.ansi8(index)
      terminal.output.should eq("\e[3#{index}m")
    end
  ensure
    terminal.try &.close
  end

  it "repaints unchanged cells at the new ceiling without losing logical colors" do
    terminal = CaptureTerminal.new(sync_updates: false)
    orange = Termisu::Color.rgb(255, 128, 0)
    terminal.set_cell(0, 0, 'X', orange, Termisu::Color.ansi256(208))
    terminal.render
    terminal.clear_captured
    terminal.color_depth = :ansi8
    terminal.render
    terminal.output.should contain("\e[33;43mX")
    terminal.get_cell(0, 0).try(&.fg).should eq(orange)
    terminal.clear_captured
    terminal.color_depth = :rgb
    terminal.render
    terminal.output.should contain("\e[38;2;255;128;0;48;5;208mX")
  ensure
    terminal.try &.close
  end
end
