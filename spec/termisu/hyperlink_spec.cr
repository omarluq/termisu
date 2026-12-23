require "../spec_helper"

private class LinkTerminal < CaptureTerminal
  property failure : String?
  CLOSE = "\e]8;;\e\\"
  OPEN  = "\e]8;id=docs;https://example.org\e\\"

  def size : {Int32, Int32}
    {5, 1}
  end

  def write(data : String, columns_advanced = 0)
    @writes << data
    check_failure(data)
  end

  def write(data : Bytes, columns_advanced = 0)
    super
    check_failure(String.new(data))
  end

  def flush
    check_failure("flush")
    super
  end

  private def check_failure(value)
    return unless failure == value
    @failure = nil
    raise IO::Error.new("partial delivery")
  end
end

private def docs_link
  Termisu::Hyperlink.new("https://example.org", id: "docs")
end

describe Termisu::Hyperlink do
  it "rejects control bytes, malformed encoding and injected parameters" do
    ["\e\\", "\a", "\n", "\r", "\0", "\u009c", "\x9d", "\x7f", ";", " "].each do |bad|
      expect_raises(ArgumentError) { Termisu::Hyperlink.new("https://example.org/#{bad}") }
      expect_raises(ArgumentError) { Termisu::Hyperlink.new("https://example.org", id: "x#{bad}") }
    end
    ["", "relative", "1:foo", "x:", "x:%", "x:%zx", "x:" + "a" * 2047].each do |uri|
      expect_raises(ArgumentError) { Termisu::Hyperlink.new(uri) }
    end
    ["", "id=x", "x:foo", "x" * 129].each do |id|
      expect_raises(ArgumentError) { Termisu::Hyperlink.new("https://example.org", id: id) }
    end
    Termisu::Hyperlink.new("https://x/%3B?q=1#ok").opening.should eq("\e]8;;https://x/%3B?q=1#ok\e\\")
  end

  it "brackets only linked runs, repaints changed IDs and erases links on plain writes" do
    terminal = LinkTerminal.new
    terminal.set_cell(0, 0, 'A', link: docs_link)
    terminal.set_cell(1, 0, "B", link: docs_link)
    terminal.set_cell(2, 0, 'C')
    terminal.render
    terminal.output.should contain("#{LinkTerminal::OPEN}AB#{LinkTerminal::CLOSE}\e[1;3HC")
    terminal.writes.clear
    terminal.set_cell(0, 0, 'A', link: docs_link)
    terminal.render
    terminal.output.should_not contain("\e]8;")
    terminal.writes.clear
    other = Termisu::Hyperlink.new("https://example.org", id: "other")
    terminal.set_cell(1, 0, 'B', link: other)
    terminal.render
    terminal.output.should contain("#{other.opening}B#{LinkTerminal::CLOSE}")
    terminal.output.should_not contain(LinkTerminal::OPEN)
    terminal.writes.clear
    terminal.set_cell(1, 0, 'B')
    terminal.render
    terminal.writes.should contain("B")
    terminal.output.should_not contain("\e]8;")
  end

  it "preserves linked blanks on resize and releases clipped or overwritten wide owners" do
    buffer = Termisu::Buffer.new(4, 1)
    buffer.set_cell(0, 0, ' ', link: docs_link)
    buffer.set_cell(1, 0, '界', link: docs_link)
    buffer.get_cell(2, 0).as(Termisu::Cell).link.should eq(docs_link)
    buffer.set_cell(2, 0, 'X')
    buffer.get_cell(1, 0).as(Termisu::Cell).link.should be_nil
    buffer.set_cell(1, 0, '界', link: docs_link)
    buffer.resize(2, 1)
    buffer.get_cell(1, 0).as(Termisu::Cell).link.should be_nil
    buffer.get_cell(0, 0).as(Termisu::Cell).default_state?.should be_false
    buffer.clear
    buffer.get_cell(0, 0).as(Termisu::Cell).should eq(Termisu::Cell.default)
  end

  it "falls back to plain text without losing link metadata" do
    renderer = CaptureRenderer.new
    buffer = Termisu::Buffer.new(1, 1)
    buffer.set_cell(0, 0, 'X', link: docs_link)
    buffer.render_to(renderer)
    renderer.writes.should contain("X")
    renderer.writes.join.should_not contain("\e]8;")
    terminal = LinkTerminal.new
    terminal.hyperlinks = false
    terminal.set_cell(0, 0, 'X', link: docs_link)
    terminal.render
    terminal.output.should_not contain("\e]8;")
    terminal.get_cell(0, 0).as(Termisu::Cell).link.should eq(docs_link)
    terminal.hyperlinks = true
    terminal.render
    terminal.output.should contain("#{LinkTerminal::OPEN}X#{LinkTerminal::CLOSE}")
  end

  it "finishes ACS inside the link before moving the cursor" do
    caps = {"acsc" => "qQ", "smacs" => "\e(0", "rmacs" => "\e(B"}
    with_mock_terminfo_database("zterm-links", create_sparse_terminfo_data(caps)) do
      terminal = LinkTerminal.new
      terminal.acs = true
      terminal.set_cell(0, 0, '─', link: docs_link)
      terminal.set_cell(3, 0, '界', link: docs_link)
      terminal.render
      terminal.output.should contain("#{LinkTerminal::OPEN}\e(0Q\e(B#{LinkTerminal::CLOSE}")
      terminal.output.should contain("#{LinkTerminal::OPEN}界#{LinkTerminal::CLOSE}")
    end
  end

  it "recovers truncated links before retrying and never emits OSC for plain frames" do
    [LinkTerminal::OPEN, "X", LinkTerminal::CLOSE, "flush"].each do |phase|
      terminal = LinkTerminal.new
      terminal.sync
      terminal.output.should_not contain("\e]8;")
      terminal.writes.clear
      terminal.failure = phase
      terminal.set_cell(0, 0, 'X', link: docs_link)
      expect_raises(IO::Error, "partial delivery") { terminal.render }
      retry_start = terminal.writes.size
      terminal.render
      terminal.output.should contain("\e\\#{LinkTerminal::CLOSE}")
      terminal.writes[retry_start..].join.should contain("#{LinkTerminal::OPEN}X#{LinkTerminal::CLOSE}")
    end
  end
end
