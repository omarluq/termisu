require "../../spec_helper"

private class ImageTerminfo < Termisu::Terminfo
  def cup_is_standard? : Bool
    false
  end

  def cursor_position_seq(row : Int32, col : Int32) : String
    "<#{row},#{col}>"
  end
end

private class InterruptedImageTerminal < CaptureTerminal
  property interrupt_at : Int32?
  property? fail_flush = false

  def write(data : Bytes, columns_advanced = 0)
    if (size = interrupt_at) && String.new(data).starts_with?("\e_G")
      @interrupt_at = nil
      super(data[0, size], columns_advanced)
      raise IO::Error.new("partial image")
    end
    super
  end

  def flush
    if fail_flush?
      @fail_flush = false
      raise IO::Error.new("image flush")
    end
    super
  end
end

describe "Terminal images" do
  image = Termisu::Graphics::Image.new(2, 2, Bytes.new(12, 255_u8))

  it "clips, skips clean frames, replaces and restores underlying text on deletion" do
    term = CaptureTerminal.new
    term.set_cell(79, 23, 'Y')
    term.place_image(0, image, x: 79, y: 23, columns: 2, rows: 2, protocol: :kitty)
    cursor = term.cursor
    term.render
    term.cursor.should eq(cursor)
    term.output.should contain("\e[24;80H\e_Ga=T,t=d,f=24,i=1414332417,p=1,s=2,v=2,w=1,h=1,c=1,r=1,C=1")
    term.clear_captured
    term.set_cell(79, 23, 'Y')
    term.render
    term.output.should be_empty
    term.place_image(0, image, x: 79, y: 23, columns: 2, rows: 2, protocol: :text)
    term.render
    term.output.should contain("\e_Gq=2,d=I,i=1414332417,p=1,a=d\e\\")
    term.output.should contain("\e[24;80H@\e")
    term.get_cell(79, 23).try(&.grapheme).should eq("Y")
    term.set_cell(79, 23, 'Z')
    term.render
    term.clear_captured
    term.delete_image(0)
    term.render
    term.output.should contain("Z")
    term.output.should_not contain("@")
    term.output.should_not contain("\e_G")
  ensure
    term.try(&.close)
  end

  it "positions every fallback row with the terminal's cursor capability" do
    term = CaptureTerminal.new(terminfo: ImageTerminfo.new)
    term.place_image(0, image, x: 2, y: 1, columns: 2, rows: 2, protocol: :text)
    term.render
    term.output.should contain("<1,2>@@<2,2>@@")
    term.output.should_not contain("\e[2;3H")
  ensure
    term.try(&.close)
  end

  it "closes links and resets style before painting fallback without changing the linked cell" do
    term = CaptureTerminal.new
    term.hyperlinks = true
    term.acs = true
    link = Termisu::Hyperlink.new("https://example.org")
    term.set_cell(79, 23, '─', attr: :bold, link: link)
    term.place_image(0, image, x: 79, y: 23, columns: 1, rows: 1, protocol: :text)
    term.render
    output = term.output
    output.index!(link.opening).should be < output.index!("\e]8;;\e\\")
    output.index!("\e]8;;\e\\").should be < output.index!("\e[24;80H@")
    term.get_cell(79, 23).try(&.link).should eq(link)
    term.clear_captured
    term.delete_image(0)
    term.render
    term.output.should contain(link.opening)
  ensure
    term.try(&.close)
  end

  it "anchors to the viewport across scroll, resize, sync and mode handoff" do
    term = CaptureTerminal.new
    term.place_image(7, image, x: 4, y: 3, columns: 2, rows: 2, protocol: :kitty)
    term.render
    term.clear_captured
    term.scroll_rows(top: 0, bottom: 10, lines: 1)
    term.render
    term.output.should contain("\e[4;5H\e_Ga=T")
    term.clear_captured
    term.resize(4, 3)
    term.render
    term.output.should contain("d=I,i=1414332424")
    term.output.should_not contain("a=T")
    term.resize(80, 24)
    term.sync
    term.output.should contain("\e[4;5H\e_Ga=T")
    term.clear_captured
    term.with_cooked_mode(preserve_screen: true) { term.output.should contain("d=I,i=1414332424") }
    term.render
    term.output.should contain("\e[4;5H\e_Ga=T")
  ensure
    term.try(&.close)
  end

  it "requires safe Sixel geometry and clips the scaled raster at the right edge" do
    term = CaptureTerminal.new
    term.place_image(1, image, x: 79, y: 0, columns: 2, rows: 2, protocol: :sixel, cell_pixels: {8, 12})
    term.render
    term.output.should contain("\e[1;80H\eP0;1q\"1;1;8;24")
    [{22, {8, 12}}, {0, nil}, {0, {Int32::MAX, 8}}, {0, {1024, 1024}}].each do |y, pixels|
      term.clear_captured
      term.place_image(1, image, x: 0, y: y, columns: 2, rows: 2, protocol: :sixel, cell_pixels: pixels)
      term.render
      term.output.should_not contain("\eP")
      term.output.should contain("@@")
    end
  ensure
    term.try(&.close)
  end

  it "rejects invalid placements and accounts for replacement within the pixel budget" do
    term = CaptureTerminal.new
    [{8, 0, 1}, {-1, 0, 1}, {0, -1, 1}, {0, 0, 4097}, {0, 0, 0}].each do |slot, x, rows|
      expect_raises(ArgumentError) { term.place_image(slot, image, x: x, y: 0, columns: 1, rows: rows) }
    end
    large = Termisu::Graphics::Image.new(2048, 2048, Bytes.new(12 * 1024 * 1024))
    2.times { term.place_image(0, large, x: 0, y: 0, columns: 1, rows: 1) }
    expect_raises(ArgumentError) { term.place_image(1, image, x: 0, y: 0, columns: 1, rows: 1) }
    term.delete_image(0)
    term.place_image(1, image, x: Int32::MAX, y: 0, columns: 1, rows: 1, protocol: :kitty)
    term.render
    term.output.should_not contain("\e_G")
  ensure
    term.try(&.close)
  end

  it "never completes an unscoped Kitty delete on a short write" do
    term = InterruptedImageTerminal.new
    term.place_image(0, image, x: 0, y: 0, columns: 1, rows: 1, protocol: :kitty)
    term.render
    term.clear_captured
    term.delete_image(0)
    term.interrupt_at = 6
    expect_raises(IO::Error, "partial image") { term.render }
    term.output.should contain("\e_Gq=2\e\\")
    term.output.should_not contain("\e_Ga=d")
    term.clear_captured
    term.render
    term.output.should contain("\e_Gq=2,d=I,i=1414332417,p=1,a=d\e\\")
  ensure
    term.try(&.close)
  end

  it "terminates partial controls, retries failed flushes and remembers potentially live IDs" do
    term = InterruptedImageTerminal.new
    term.place_image(0, image, x: 0, y: 0, columns: 1, rows: 1, protocol: :kitty)
    term.interrupt_at = 8
    expect_raises(IO::Error, "partial image") { term.render }
    term.output.should contain("\e_Ga=T,t\e\\")
    term.clear_captured
    term.render
    term.output.should contain("d=I,i=1414332417")
    term.clear_captured
    term.fail_flush = true
    expect_raises(IO::Error, "image flush") { term.sync }
    term.clear_captured
    term.render
    term.output.should start_with("\e\\")
    term.output.should contain("d=I,i=1414332417")
    term.output.should contain("\e_Ga=T")
  ensure
    term.try(&.close)
  end
end
