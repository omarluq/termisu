require "../../spec_helper"

private class ACSCapture < CaptureTerminal
  getter batches = [] of Tuple(String, Int32)
  property? fail_batch = false

  def size : {Int32, Int32}
    {12, 1}
  end

  def write(data : Bytes, columns_advanced = 0)
    if columns_advanced > 0
      @batches << {String.new(data), columns_advanced}
      raise IO::Error.new("partial batch") if fail_batch?
    end
    super
  end
end

private def acs_caps
  {"acsc" => "qQxX", "smacs" => "\e(0", "rmacs" => "\e(B"}
end

describe Termisu::ACS do
  it "rejects incomplete, ambiguous and unsafe capability sets" do
    %w(acsc smacs rmacs).each do |key|
      caps = acs_caps
      caps.delete(key)
      Termisu::ACS.build(caps).should be_nil
    end
    ["", "qQx", "qQqZ", "q\e", "q\xC4", "aA"].each do |map|
      Termisu::ACS.build(acs_caps.merge({"acsc" => map})).should be_nil
    end
    %w(smacs rmacs enacs).each do |key|
      Termisu::ACS.build(acs_caps.merge({key => "\e[2J"})).should be_nil
    end
  end

  it "isolates damaged ACS offsets from required capabilities" do
    data = create_sparse_terminfo_data(acs_caps.merge({"clear" => "custom"}), ["enacs"])
    with_mock_terminfo_database("zterm-acs", data) do
      info = Termisu::Terminfo.new
      info.clear_screen_seq.should eq("custom")
      info.build_acs.should be_nil
    end
  end

  it "switches only exact mapped cells in a single batch without changing widths" do
    caps = acs_caps.merge({"acsc" => "qQxXl\xC4k\e"})
    with_mock_terminfo_database("zterm-acs", create_sparse_terminfo_data(caps)) do
      terminal = ACSCapture.new(sync_updates: false)
      terminal.acs?.should be_false
      ["─", "─", "q", "│", "┌", "┐", "┼", "─\u0301", "界"].each_with_index do |glyph, x|
        terminal.set_cell(x, 0, glyph).should be_true
      end
      terminal.render
      terminal.output.should contain("──q│┌┐┼─\u0301界")
      terminal.batches.clear
      terminal.acs = true
      terminal.render
      terminal.batches.should eq([{"\e(0QQ\e(Bq\e(0X\e(B┌┐┼─\u0301界  ", 12}])
      cell = terminal.get_cell(0, 0).as(Termisu::Cell)
      cell.grapheme.should eq("─")
      cell.width.should eq(1)
      terminal.acs = true
      terminal.render
      terminal.batches.size.should eq(1)
      terminal.acs = false
      terminal.render
      terminal.batches.last.first.should eq("──q│┌┐┼─\u0301界  ")
    end
  end

  it "enables once, brackets each style batch and reinitializes after a reset" do
    caps = {"acsc" => "jjkkllmmnnqqttuuvvwwxx", "enacs" => "\e)0$<2>", "smacs" => "\x0e", "rmacs" => "\x0f"}
    with_mock_terminfo_database("zterm-acs", create_sparse_terminfo_data(caps)) do
      terminal = ACSCapture.new(sync_updates: false)
      terminal.acs = true
      "┘┐┌└┼─├┤┴┬│".each_char_with_index { |glyph, x| terminal.set_cell(x, 0, glyph) }
      terminal.set_cell(11, 0, '─', attr: Termisu::Attribute::Bold)
      terminal.render
      terminal.batches.should eq([{"\e)0\x0ejklmnqtuvwx\x0f", 11}, {"\x0eq\x0f", 1}])
      terminal.reset_render_state
      terminal.sync
      terminal.batches[-2].first.should start_with("\e)0\x0e")
    end
  end

  it "repeats enacs when a direct buffer render or sync fails before delivery" do
    caps = {"acsc" => "qq", "enacs" => "\e)0", "smacs" => "\x0e", "rmacs" => "\x0f"}
    with_mock_terminfo_database("zterm-acs", create_sparse_terminfo_data(caps)) do
      [false, true].each do |sync|
        renderer = ACSCapture.new(sync_updates: false)
        renderer.acs = true
        buffer = Termisu::Buffer.new(1, 1)
        buffer.set_cell(0, 0, '─')
        renderer.fail_batch = true
        expect_raises(IO::Error, "partial batch") do
          sync ? buffer.sync_to(renderer) : buffer.render_to(renderer)
        end
        renderer.fail_batch = false
        buffer.render_to(renderer)
        renderer.batches.last.should eq({"\e)0\x0eq\x0f", 1})
      end
    end
  end

  it "flushes a pending charset exit before handing control to cooked mode" do
    with_mock_terminfo_database("zterm-acs", create_sparse_terminfo_data(acs_caps)) do
      terminal = ACSCapture.new(sync_updates: false)
      terminal.acs = true
      terminal.set_cell(0, 0, '─')
      terminal.fail_batch = true
      expect_raises(IO::Error, "partial batch") { terminal.render }
      terminal.fail_batch = false
      terminal.acs = false
      terminal.clear_captured
      terminal.with_mode(Termisu::Terminal::Mode.cooked, preserve_screen: true) do
        terminal.writes.first.should eq("\e(B")
        terminal.captured_flush_count.should be > 0
      end
    end
  end

  it "restores text mode before retrying a partial write even after disabling ACS" do
    with_mock_terminfo_database("zterm-acs", create_sparse_terminfo_data(acs_caps)) do
      terminal = ACSCapture.new(sync_updates: false)
      terminal.acs = true
      terminal.set_cell(0, 0, '─')
      terminal.fail_batch = true
      expect_raises(IO::Error, "partial batch") { terminal.render }
      terminal.fail_batch = false
      terminal.acs = false
      terminal.clear_captured
      terminal.render
      terminal.writes.first.should eq("\e(B")
      terminal.batches.last.should eq({"─           ", 12})
    end
  end
end
