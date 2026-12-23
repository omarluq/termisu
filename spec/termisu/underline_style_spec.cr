require "../spec_helper"
require "../../src/termisu/testing/screen"

private class UnderlineCapture < CaptureTerminal
  property? fail_flush = false

  def size : {Int32, Int32}
    {6, 1}
  end

  def flush
    raise IO::Error.new("failed frame") if @fail_flush
    super
  end
end

private class LegacyUnderlineCaps < Termisu::Terminfo
  def attrs_are_standard? : Bool
    false
  end
end

describe Termisu::UnderlineStyle do
  it "keeps underline style and color independent of linked batches" do
    terminal = UnderlineCapture.new(sync_updates: false)
    terminal.extended_underlines = true
    link = Termisu::Hyperlink.new("https://example.org")
    color = Termisu::Color.red
    terminal.set_cell(0, 0, "A", underline_style: :curly, underline_color: color, link: link)
    terminal.set_cell(1, 0, 'B', underline_style: :curly, underline_color: color, link: link)
    terminal.render
    terminal.output.should contain("4:3;58;5;1;37;49m#{link.opening}AB\e]8;;\e\\")
    cell = terminal.get_cell(0, 0).as(Termisu::Cell)
    cell.link.should eq(link)
    cell.underline_style.should eq(Termisu::UnderlineStyle::Curly)
    cell.underline_color.should eq(color)
  end

  it "preserves public single underline keys and plain output" do
    legacy = Termisu::Cell.new("a", attr: Termisu::Attribute::Underline)
    legacy.key.should eq(2_u128 | (8_u128 << 16) | (97_u128 << 84) | (1_u128 << 116))
    Termisu::Cell.new("a", underline_style: :single).key.should eq(legacy.key)
    terminal = UnderlineCapture.new(sync_updates: false)
    terminal.extended_underlines?.should be_false
    terminal.set_cell(0, 0, 'a', underline_style: :curly, underline_color: Termisu::Color.red)
    terminal.render
    terminal.output.should contain("\e[4;37;49ma")
    terminal.output.should_not contain("58;")
    terminal.extended_underlines = true
    terminal.render
    terminal.output.should contain("4:3;58;5;1")
    terminal.clear_captured
    terminal.extended_underlines = false
    terminal.render
    terminal.output.should contain("\e[4;37;49ma")
  end

  it "round trips compact colors, wide cells and edits without changing unrelated fields" do
    colors = [Termisu::Color.default, Termisu::Color.ansi256(-1), Termisu::Color.white,
              Termisu::Color.ansi256(255), Termisu::Color.rgb(0, 0, 0), Termisu::Color.rgb(255, 255, 255)]
    buffer = Termisu::Buffer.new(2, 1)
    keys = Set(UInt128).new
    colors.each do |foreground|
      colors.each do |background|
        colors.each do |color|
          buffer.set_cell(0, 0, "界", foreground, background, underline_style: :dashed, underline_color: color).should be_true
          cell = buffer.get_cell(0, 0).as(Termisu::Cell)
          cell.fg.should eq(foreground)
          cell.bg.should eq(background)
          cell.underline_color.should eq(color)
          cell.underline_style.dashed?.should be_true
          keys.add?(cell.key).should be_true
          buffer.get_cell(1, 0).as(Termisu::Cell).continuation?.should be_true
          cell.grapheme = "!"
          cell.fg = background
          cell.bg = foreground
          cell.attr |= Termisu::Attribute::Bold
          cell.key.should eq(Termisu::Cell.new("!", fg: background, bg: foreground, attr: Termisu::Attribute::Bold,
            underline_style: :dashed, underline_color: color).key)
          cell.attr = Termisu::Attribute::None
          cell.key.should eq(Termisu::Cell.new("!", fg: background, bg: foreground).key)
        end
      end
    end
    buffer.set_cell(1, 0, 'x').should be_true
    buffer.get_cell(0, 0).as(Termisu::Cell).default_state?.should be_true
  end

  it "tracks color changes stored entirely above the legacy key, including wide glyphs" do
    terminal = UnderlineCapture.new(sync_updates: false)
    terminal.extended_underlines = true
    terminal.set_cell(0, 0, "界", underline_color: Termisu::Color.rgb(0, 0, 0))
    terminal.render
    terminal.clear_captured
    terminal.set_cell(0, 0, "界", underline_color: Termisu::Color.rgb(4, 0, 0))
    terminal.render
    terminal.output.should contain("58;2;4;0;0m界")
    expect_raises(ArgumentError) do
      terminal.set_cell(0, 0, 'x', underline_style: Termisu::UnderlineStyle.new(255_u8))
    end
  end

  it "splits only at style boundaries and selectively resets color and shape" do
    terminal = UnderlineCapture.new(sync_updates: false)
    terminal.extended_underlines = true
    color = Termisu::Color.rgb(1, 2, 3)
    terminal.set_cell(0, 0, 'a', underline_style: :double, underline_color: color)
    terminal.set_cell(1, 0, "b", underline_style: :double, underline_color: color)
    terminal.set_cell(2, 0, 'c', underline_style: :curly, underline_color: color)
    terminal.set_cell(3, 0, 'd', underline_style: :dotted)
    terminal.set_cell(4, 0, 'e', underline_style: :dashed)
    terminal.set_cell(5, 0, 'f', underline_color: Termisu::Color.ansi256(255))
    terminal.render
    terminal.writes.should contain("ab")
    terminal.output.should contain("4:2;58;2;1;2;3;37;49mab\e[1;3H\e[4:3mc\e[1;4H\e[4:4;59md")
    terminal.output.should contain("\e[1;5H\e[4:5me\e[1;6H\e[4;58;5;255mf")
    terminal.clear_captured
    terminal.set_cell(5, 0, 'f', underline_color: Termisu::Color.ansi256(255))
    terminal.render
    terminal.output.should eq("\e[1;1H\e[?25l\e[1;1H\e[?25l")
    terminal.set_cell(5, 0, 'f', underline_color: Termisu::Color.ansi256(22))
    terminal.render
    terminal.output.should contain("\e[58;5;22mf")
    terminal.clear_cells
    terminal.render
    terminal.output.should contain("\e[24;59m      ")
  end

  it "quantizes and caches physical colors while retaining logical colors on retry" do
    terminal = UnderlineCapture.new(sync_updates: false)
    terminal.extended_underlines = true
    terminal.color_depth = :ansi256
    color = Termisu::Color.rgb(255, 255, 255)
    terminal.set_cell(0, 0, 'a', underline_color: color)
    terminal.set_cell(1, 0, 'b', underline_color: Termisu::Color.ansi256(231))
    terminal.fail_flush = true
    expect_raises(IO::Error) { terminal.render }
    terminal.fail_flush = false
    terminal.clear_captured
    terminal.render
    terminal.output.should contain("4;58;5;231;37;49ma\e[1;2Hb\e[1;3H\e[24;59m")
    terminal.get_cell(0, 0).as(Termisu::Cell).underline_color.should eq(color)
    terminal.color_depth = :ansi8
    terminal.render
    terminal.output.should contain("4;58;5;7;")
  end

  it "falls back to plain underline for custom renderers and nonstandard terminfo" do
    buffer = Termisu::Buffer.new(1, 1)
    buffer.set_cell(0, 0, 'x', underline_style: :dotted)
    renderer = MockRenderer.new
    buffer.render_to(renderer)
    renderer.underline_count.should eq(1)
    terminal = UnderlineCapture.new(sync_updates: false, terminfo: LegacyUnderlineCaps.new)
    terminal.extended_underlines = true
    terminal.set_cell(0, 0, 'x', underline_style: :dashed, underline_color: Termisu::Color.red)
    terminal.render
    terminal.output.should contain("\e[4m")
    terminal.output.should_not contain("58;")
  end

  it "ends ACS before switching underline variants" do
    caps = {"acsc" => "qQ", "smacs" => "\e(0", "rmacs" => "\e(B"}
    with_mock_terminfo_database("zterm-underline", create_sparse_terminfo_data(caps)) do
      terminal = UnderlineCapture.new(sync_updates: false)
      terminal.extended_underlines = true
      terminal.acs = true
      terminal.set_cell(0, 0, '─', underline_style: :double)
      terminal.set_cell(1, 0, '─', underline_style: :curly)
      terminal.render
      terminal.output.should contain("\e(0Q\e(B\e[1;2H\e[4:3m\e(0Q\e(B")
    end
  end

  it "groups equal decorations but separates shape and color changes in styled snapshots" do
    screen = Termisu::Testing::Screen.new(5, 1)
    screen.feed("\e[4:3;58;5;1mab\e[4:5mc\e[58;5;2md\e[4;59me")
    snapshot = screen.to_styled_s
    prefix = "fg=default bg=default attr=Underline"
    snapshot.should contain(%(r0 c0-1 "ab" #{prefix} underline_style=Curly underline_color=ansi256(1)))
    snapshot.should contain(%(r0 c2 "c" #{prefix} underline_style=Dashed underline_color=ansi256(1)))
    snapshot.should contain(%(r0 c3 "d" #{prefix} underline_style=Dashed underline_color=ansi256(2)))
    snapshot.should contain(%(r0 c4 "e" #{prefix}\n))
  end

  it "distinguishes subparameters from separate attributes across screen reads" do
    screen = Termisu::Testing::Screen.new(6, 1)
    screen.feed("\e[4:")
    screen.feed("3;58;2;1;2;3ma\e[24mb\e[4;3mc\e[59md\e[0me")
    screen.cell(0, 0).underline_style.curly?.should be_true
    screen.cell(0, 0).attr.should eq(Termisu::Attribute::Underline)
    screen.cell(1, 0).attr.should eq(Termisu::Attribute::None)
    screen.cell(2, 0).attr.italic?.should be_true
    screen.cell(2, 0).underline_color.should eq(Termisu::Color.rgb(1, 2, 3))
    screen.cell(3, 0).underline_color.default?.should be_true
    screen.cell(4, 0).underline_style.none?.should be_true
  end
end
