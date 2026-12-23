require "../spec_helper"

private class ScrollTerminfo < Termisu::Terminfo
  def initialize(reverse = "\eM")
    super()
    @caps = @caps.merge({"csr" => "\e[%i%p1%d;%p2%dr", "ind" => "\n", "ri" => reverse})
  end

  def cup_is_standard? : Bool
    true
  end
end

private class ScrollTerminal < CaptureTerminal
  property failure : String?

  def size : {Int32, Int32}
    {5, 5}
  end

  def write(data : String, columns_advanced = 0)
    @writes << data
    raise "scroll write failed" if data == @failure
  end

  def flush
    raise "scroll flush failed" if @failure == "flush"
    super
  end
end

private def scroll_terminal(reverse = "\eM")
  terminal = ScrollTerminal.new(terminfo: ScrollTerminfo.new(reverse))
  terminal.move_cursor(2, 4)
  terminal.show_cursor
  terminal.set_cell(0, 0, 'H')
  terminal.set_cell(0, 1, 'A')
  terminal.set_cell(3, 2, '界')
  terminal.set_cell(0, 3, "e\u0301")
  terminal.set_cell(0, 4, 'F')
  terminal.render
  terminal.clear_captured
  terminal
end

describe Termisu::Buffer do
  it "moves staged whole rows, including styles, occupancy and damage, for ordinary renderers" do
    buffer = Termisu::Buffer.new(5, 6)
    renderer = MockRenderer.new
    buffer.set_cell(0, 0, 'H')
    buffer.set_cell(0, 5, 'F')
    buffer.set_cell(3, 1, '界', fg: Termisu::Color.red)
    buffer.set_cell(0, 2, "e\u0301")
    buffer.scroll_rows(top: 1, bottom: 4, lines: -2)
    buffer.get_cell(3, 3).as(Termisu::Cell).fg.should eq(Termisu::Color.red)
    buffer.get_cell(4, 3).as(Termisu::Cell).continuation?.should be_true
    buffer.get_cell(0, 4).as(Termisu::Cell).grapheme.should eq("e\u0301")
    buffer.render_to(renderer)
    renderer.write_calls.join.should contain("界")
    renderer.write_calls.join.should contain("H")
    renderer.write_calls.join.should contain("F")
    buffer.clear
    buffer.get_cell(3, 3).as(Termisu::Cell).grapheme.should eq(" ")
    buffer.get_cell(4, 3).as(Termisu::Cell).continuation?.should be_false
  end

  it "validates before mutation and clamps extreme distances without overflow" do
    buffer = Termisu::Buffer.new(1, 3)
    buffer.set_cell(0, 1, 'X')
    [{-1, 1}, {1, 0}, {0, Int32::MAX}].each do |top, bottom|
      expect_raises(ArgumentError) { buffer.scroll_rows(top: top, bottom: bottom, lines: 0) }
    end
    buffer.scroll_rows(top: 0, bottom: 2, lines: 0)
    buffer.get_cell(0, 1).as(Termisu::Cell).grapheme.should eq("X")
    [Int32::MIN, Int32::MAX].each do |lines|
      buffer.set_cell(0, 1, 'X')
      buffer.scroll_rows(top: 1, bottom: 1, lines: lines)
      buffer.get_cell(0, 1).as(Termisu::Cell).grapheme.should eq(" ")
    end
  end
end

describe Termisu::Terminal do
  it "shifts linked rows without repainting retained cells after accelerated scroll" do
    terminal = ScrollTerminal.new(terminfo: ScrollTerminfo.new)
    first = Termisu::Hyperlink.new("https://example.org", id: "first")
    second = Termisu::Hyperlink.new("https://example.org", id: "second")
    terminal.set_cell(0, 1, 'X', link: first)
    terminal.set_cell(0, 2, 'X', link: second)
    terminal.render
    terminal.clear_captured

    terminal.scroll_rows(top: 1, bottom: 2, lines: 1)
    terminal.get_cell(0, 1).as(Termisu::Cell).link.should eq(second)
    terminal.get_cell(0, 2).should eq(Termisu::Cell.default)
    terminal.render
    terminal.output.should contain("\e[2;3r")
    terminal.output.should_not contain("\e]8;")
    terminal.clear_captured

    terminal.set_cell(0, 1, 'X', link: first)
    terminal.render
    terminal.output.should contain("#{first.opening}X\e]8;;\e\\")
    terminal.output.should_not contain(second.opening)
  end

  it "redraws link-only differences when a staged edit forces ordinary scrolling" do
    terminal = ScrollTerminal.new(terminfo: ScrollTerminfo.new)
    first = Termisu::Hyperlink.new("https://example.org/first")
    second = Termisu::Hyperlink.new("https://example.org/second")
    terminal.set_cell(0, 1, 'X', link: first)
    terminal.set_cell(0, 2, 'X', link: second)
    terminal.render
    terminal.clear_captured

    terminal.set_cell(1, 1, ' ', link: first)
    terminal.scroll_rows(top: 1, bottom: 2, lines: -1)
    terminal.render
    terminal.get_cell(0, 1).should eq(Termisu::Cell.default)
    terminal.get_cell(1, 2).as(Termisu::Cell).link.should eq(first)
    terminal.output.should contain("#{first.opening}X \e]8;;\e\\")
    terminal.output.should_not contain(second.opening)
  end

  it "scrolls both ways inside a frame and restores margins and cursor before flushing" do
    terminal = scroll_terminal
    cursor = terminal.cursor
    terminal.scroll_rows(top: 1, bottom: 3, lines: 1)
    terminal.set_cell(0, 3, 'Z')
    terminal.output.should be_empty
    terminal.render
    terminal.output.should contain("\e[2;4r\e[4;1H\n\e[r\e[4;1H")
    terminal.output.should contain("Z")
    terminal.output.should_not contain("界")
    terminal.output.should_not contain("e\u0301")
    terminal.output.should contain("\e[5;3H")
    terminal.cursor.should eq(cursor)
    terminal.captured_flush_count.should eq(1)
    terminal.clear_captured
    terminal.scroll_rows(top: 1, bottom: 3, lines: -2)
    terminal.render
    terminal.output.should contain("\e[2;4r\e[2;1H\eM\eM\e[r")
    terminal.output.should_not contain("界")
    terminal.get_cell(3, 3).as(Termisu::Cell).grapheme.should eq("界")
    terminal.get_cell(0, 0).as(Termisu::Cell).grapheme.should eq("H")
    terminal.get_cell(0, 4).as(Termisu::Cell).grapheme.should eq("F")
    terminal.clear_captured
    terminal.render
    terminal.output.should be_empty
  ensure
    terminal.try(&.close)
  end

  it "redraws without reverse index and discards stale hints on resize, sync or another scroll" do
    terminal = scroll_terminal("")
    terminal.scroll_rows(top: 1, bottom: 3, lines: -1)
    terminal.render
    terminal.output.should contain("界")
    terminal.scroll_rows(top: 1, bottom: 3, lines: 1)
    terminal.resize(4, 5)
    terminal.resize(5, 5)
    terminal.render
    terminal.scroll_rows(top: 1, bottom: 3, lines: 1)
    terminal.sync
    terminal.set_cell(0, 1, 'B')
    terminal.render
    2.times { terminal.scroll_rows(top: 1, bottom: 3, lines: 1) }
    terminal.render
    terminal.output.should_not contain("\e[2;4r")
  ensure
    terminal.try(&.close)
  end

  ["\e[2;4r", "\n", "\e[r", "flush"].each do |failure|
    it "restores margins and retries the desired frame without replay after #{failure.inspect} failure" do
      terminal = scroll_terminal
      cursor = terminal.cursor
      terminal.scroll_rows(top: 1, bottom: 3, lines: 1)
      terminal.failure = failure
      expect_raises(Exception, /scroll .* failed/) { terminal.render }
      terminal.output.should match(/\e\[r.*\e\[5;3H.*\e\[\?2026l/)
      terminal.cursor.should eq(cursor)
      terminal.failure = nil
      terminal.clear_captured
      terminal.render
      terminal.output.should start_with("\e[r")
      terminal.output.should_not contain("\e[2;4r")
      terminal.output.should contain("界")
      terminal.get_cell(3, 1).as(Termisu::Cell).grapheme.should eq("界")
    ensure
      terminal.try(&.close)
    end
  end
end
