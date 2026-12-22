require "../spec_helper"

struct Termisu::Cell
  def self.intern_count_for_spec : Int32
    @@grapheme_intern_mutex.synchronize { @@grapheme_intern.size }
  end
end

private class RenderFaultRenderer < MockRenderer
  enum Phase
    Move
    Sgr
    Write
    Flush
  end

  property fail_phase : Phase?
  getter? failed : Bool = false

  def initialize(@fail_phase : Phase?)
  end

  def move_cursor(x : Int32, y : Int32)
    fail_once(Phase::Move)
    super
  end

  def apply_sgr(
    fg : Termisu::Color,
    bg : Termisu::Color,
    attr : Termisu::Attribute,
    old_fg : Termisu::Color?,
    old_bg : Termisu::Color?,
    old_attr : Termisu::Attribute,
  ) : Nil
    fail_once(Phase::Sgr)
    super
  end

  def write(data : String, columns_advanced = 0)
    fail_once(Phase::Write)
    super
  end

  def flush
    fail_once(Phase::Flush)
    super
  end

  private def fail_once(phase : Phase) : Nil
    return if @fail_phase != phase || @failed

    @failed = true
    raise "injected #{phase} failure"
  end
end

private class CachedRenderFaultRenderer < CaptureRenderer
  property? fail_next_move : Bool = false

  def move_cursor(x : Int32, y : Int32)
    if @fail_next_move
      @fail_next_move = false
      raise "injected cached move failure"
    end
    super
  end
end

describe Termisu::Buffer do
  describe ".new" do
    it "rejects negative dimensions before calculating the cell count" do
      expect_raises(ArgumentError) { Termisu::Buffer.new(Int32::MIN, 2) }
      expect_raises(ArgumentError) { Termisu::Buffer.new(2, Int32::MIN) }
    end

    it "creates a buffer with specified dimensions" do
      buffer = Termisu::Buffer.new(80, 24)
      buffer.width.should eq(80)
      buffer.height.should eq(24)
    end

    it "initializes all cells to default" do
      buffer = Termisu::Buffer.new(10, 5)
      cell = buffer.get_cell(0, 0)
      cell.should_not be_nil
      cell.as(Termisu::Cell).grapheme.should eq(" ")
      cell.as(Termisu::Cell).fg.should eq(Termisu::Color.white)
      cell.as(Termisu::Cell).bg.should eq(Termisu::Color.default)
    end
  end

  describe "#set_cell" do
    it "accepts a multi-codepoint grapheme string" do
      buffer = Termisu::Buffer.new(10, 5)
      buffer.set_cell(0, 0, "❤️").should be_true

      cell = buffer.get_cell(0, 0)
      cell.should_not be_nil
      cell.as(Termisu::Cell).grapheme.should eq("❤️")
    end

    it "sets a cell at valid coordinates" do
      buffer = Termisu::Buffer.new(10, 5)
      result = buffer.set_cell(5, 2, 'A', fg: Termisu::Color.green, bg: Termisu::Color.red)
      result.should be_true

      cell = buffer.get_cell(5, 2)
      cell.should_not be_nil
      cell.as(Termisu::Cell).grapheme.should eq("A")
      cell.as(Termisu::Cell).fg.should eq(Termisu::Color.green)
      cell.as(Termisu::Cell).bg.should eq(Termisu::Color.red)
    end

    it "round-trips the ansi256 default index (-1) through the key planes" do
      buffer = Termisu::Buffer.new(10, 5)
      buffer.set_cell(0, 0, 'A', fg: Termisu::Color.ansi256(-1), bg: Termisu::Color.ansi256(-1)).should be_true

      cell = buffer.get_cell(0, 0)
      cell.should_not be_nil
      cell.as(Termisu::Cell).fg.should eq(Termisu::Color.ansi256(-1))
      cell.as(Termisu::Cell).bg.should eq(Termisu::Color.ansi256(-1))
    end

    it "returns false for out of bounds x" do
      buffer = Termisu::Buffer.new(10, 5)
      buffer.set_cell(-1, 2, 'A').should be_false
      buffer.set_cell(10, 2, 'A').should be_false
    end

    it "returns false for out of bounds y" do
      buffer = Termisu::Buffer.new(10, 5)
      buffer.set_cell(5, -1, 'A').should be_false
      buffer.set_cell(5, 5, 'A').should be_false
    end

    it "rejects String, Char, and unsafe Char writes for zero dimensions" do
      [Termisu::Buffer.new(0, 0), Termisu::Buffer.new(0, 2), Termisu::Buffer.new(2, 0)].each do |buffer|
        buffer.set_cell(0, 0, "A").should be_false
        buffer.set_cell(0, 0, 'A').should be_false
        buffer.set_cell(0, 0, (-1).unsafe_chr).should be_false
      end
    end

    it "returns false for C0 control characters (except space)" do
      buffer = Termisu::Buffer.new(10, 5)
      buffer.set_cell(0, 0, '\u{0}').should be_false  # NUL
      buffer.set_cell(0, 0, '\u{1}').should be_false  # SOH
      buffer.set_cell(0, 0, '\t').should be_false     # Tab
      buffer.set_cell(0, 0, '\n').should be_false     # Newline
      buffer.set_cell(0, 0, '\r').should be_false     # Carriage return
      buffer.set_cell(0, 0, '\u{1F}').should be_false # US
    end

    it "returns false for C1 control characters" do
      buffer = Termisu::Buffer.new(10, 5)
      buffer.set_cell(0, 0, '\u{7F}').should be_false # DEL
      buffer.set_cell(0, 0, '\u{80}').should be_false # PAD
      buffer.set_cell(0, 0, '\u{9F}').should be_false # APC
    end

    it "returns false for standalone combining marks (width 0)" do
      buffer = Termisu::Buffer.new(10, 5)
      buffer.set_cell(0, 0, '\u{0301}').should be_false # Combining acute accent
      buffer.set_cell(0, 0, '\u{0300}').should be_false # Combining grave accent
      buffer.set_cell(0, 0, '\u{0303}').should be_false # Combining tilde
    end

    it "does not mutate neighboring cells when rejecting width-0 write" do
      buffer = Termisu::Buffer.new(10, 5)
      buffer.set_cell(0, 0, 'A')
      buffer.set_cell(1, 0, 'B')

      # Width-0 write at position 0 should be rejected without side effects
      buffer.set_cell(0, 0, '\u{0301}').should be_false

      # Adjacent cells should remain intact
      cell0 = buffer.get_cell(0, 0)
      cell1 = buffer.get_cell(1, 0)
      cell0.as(Termisu::Cell).grapheme.should eq("A")
      cell1.as(Termisu::Cell).grapheme.should eq("B")
    end

    it "returns true for space (0x20)" do
      buffer = Termisu::Buffer.new(10, 5)
      buffer.set_cell(0, 0, ' ').should be_true
      cell = buffer.get_cell(0, 0)
      cell.as(Termisu::Cell).grapheme.should eq(" ")
    end

    it "returns true for printable characters above 0x20" do
      buffer = Termisu::Buffer.new(10, 5)
      buffer.set_cell(0, 0, '!').should be_true # 0x21
      buffer.set_cell(0, 0, 'A').should be_true # 0x41
      buffer.set_cell(0, 0, '~').should be_true # 0x7E
    end

    it "pins validation behavior at the single-byte fast-path boundary" do
      buffer = Termisu::Buffer.new(10, 5)
      buffer.set_cell(0, 0, "").should be_false                        # empty string rejected
      buffer.set_cell(0, 0, "\u{7F}").should be_false                  # DEL rejected as control
      buffer.set_cell(0, 0, '\u{80}').should be_false                  # C1 control rejected (2-byte UTF-8)
      buffer.set_cell(0, 0, String.new(Bytes[0xFF_u8])).should be_true # invalid byte keeps replacement-char acceptance
    end

    it "emits valid replacement text for malformed UTF-8 on initial and repeated redraws" do
      buffer = Termisu::Buffer.new(1, 1)
      renderer = MockRenderer.new
      buffer.set_cell(0, 0, String.new(Bytes[0xFF])).should be_true
      buffer.render_to(renderer)
      buffer.invalidate
      buffer.render_to(renderer)
      buffer.set_cell(0, 0, 'A')
      buffer.render_to(renderer)
      buffer.render_to(renderer)

      renderer.write_calls.should eq(["\uFFFD", "\uFFFD", "A"])
    end

    it "retains exact graphemes for equal-content String and Char rewrites" do
      buffer = Termisu::Buffer.new(6, 1)
      renderer = MockRenderer.new
      style = Termisu::Attribute::Bold | Termisu::Attribute::Underline
      original = String.new("e\u{301}".to_slice)

      buffer.set_cell(1, 0, original,
        fg: Termisu::Color.rgb(1, 2, 3), bg: Termisu::Color.ansi256(42), attr: style).should be_true
      buffer.set_cell(3, 0, '中', fg: Termisu::Color.red, attr: Termisu::Attribute::Reverse).should be_true
      buffer.render_to(renderer)
      renderer.clear

      equal_copy = String.new(original.to_slice)
      equal_copy.should_not be(original)
      buffer.set_cell(1, 0, equal_copy,
        fg: Termisu::Color.rgb(1, 2, 3), bg: Termisu::Color.ansi256(42), attr: style).should be_true
      buffer.set_cell(3, 0, '中', fg: Termisu::Color.red, attr: Termisu::Attribute::Reverse).should be_true
      buffer.render_to(renderer)

      renderer.write_calls.should be_empty
      buffer.get_cell(1, 0).as(Termisu::Cell).grapheme.should be(original)
      buffer.get_cell(3, 0).as(Termisu::Cell).width.should eq(2u8)
      buffer.get_cell(4, 0).as(Termisu::Cell).continuation?.should be_true

      buffer.set_cell(1, 0, equal_copy,
        fg: Termisu::Color.rgb(1, 2, 3), bg: Termisu::Color.ansi256(42),
        attr: Termisu::Attribute::Bold).should be_true
      buffer.get_cell(1, 0).as(Termisu::Cell).attr.should eq(Termisu::Attribute::Bold)
    end

    it "rejects unsafe non-scalar Char values without mutation" do
      buffer = Termisu::Buffer.new(5, 1)
      buffer.set_cell(1, 0, '中', fg: Termisu::Color.green).should be_true
      before = Array.new(5) { |x| buffer.get_cell(x, 0) }

      [-1, 0xD800, 0xDFFF, 0x110000, Int32::MAX].each do |codepoint|
        buffer.set_cell(2, 0, codepoint.unsafe_chr, attr: Termisu::Attribute::Bold).should be_false
        Array.new(5) { |x| buffer.get_cell(x, 0) }.should eq(before)
      end

      [0xD7FF, 0xE000, Char::MAX_CODEPOINT].each_with_index do |codepoint, x|
        ch = codepoint.unsafe_chr
        buffer.set_cell(x, 0, ch).should be_true
        buffer.get_cell(x, 0).as(Termisu::Cell).grapheme.should eq(ch.to_s)
      end
    end

    it "keeps wide neighbors intact when malformed submissions are rejected" do
      buffer = Termisu::Buffer.new(5, 1)
      buffer.set_cell(1, 0, '中', fg: Termisu::Color.blue).should be_true
      buffer.set_cell(3, 0, 'X').should be_true
      before = Array.new(5) { |x| buffer.get_cell(x, 0) }

      ["", "AB", "\u{301}", "\u{7F}", String.new(Bytes[0xFF_u8, 0xFF_u8])].each do |invalid|
        buffer.set_cell(2, 0, invalid, attr: Termisu::Attribute::Bold).should be_false
        Array.new(5) { |x| buffer.get_cell(x, 0) }.should eq(before)
      end

      buffer.set_cell(4, 0, '中').should be_false
      Array.new(5) { |x| buffer.get_cell(x, 0) }.should eq(before)
    end

    it "keeps Char and String submissions equivalent across generated overlaps" do
      char_buffer = Termisu::Buffer.new(9, 3)
      string_buffer = Termisu::Buffer.new(9, 3)
      chars = ['A', ' ', 'é', '中', '😀', '\u{301}', '\u{7F}', 'Z']
      colors = [Termisu::Color.white, Termisu::Color.red, Termisu::Color.ansi256(42)]
      attrs = [Termisu::Attribute::None, Termisu::Attribute::Bold, Termisu::Attribute::Reverse]

      240.times do |iteration|
        ch = chars[(iteration * 7 + 3) % chars.size]
        x = (iteration * 5 + iteration // 7) % 9
        y = (iteration * 2 + iteration // 11) % 3
        fg = colors[(iteration * 2 + 1) % colors.size]
        bg = colors[(iteration + 2) % colors.size]
        attr = attrs[(iteration * 5) % attrs.size]

        char_result = char_buffer.set_cell(x, y, ch, fg: fg, bg: bg, attr: attr)
        string_result = string_buffer.set_cell(x, y, ch.to_s, fg: fg, bg: bg, attr: attr)
        char_result.should eq(string_result)

        3.times do |row|
          9.times do |col|
            char_cell = char_buffer.get_cell(col, row).as(Termisu::Cell)
            char_cell.should eq(string_buffer.get_cell(col, row))

            if char_cell.continuation?
              col.should be > 0
              char_buffer.get_cell(col - 1, row).as(Termisu::Cell).width.should eq(2u8)
            elsif char_cell.width == 2
              col.should be < 8
              char_buffer.get_cell(col + 1, row).as(Termisu::Cell).continuation?.should be_true
            end
          end
        end
      end
    end

    it "sets cell with attributes" do
      buffer = Termisu::Buffer.new(10, 5)
      buffer.set_cell(3, 3, 'B', attr: Termisu::Attribute::Bold)

      cell = buffer.get_cell(3, 3)
      cell.as(Termisu::Cell).attr.should eq(Termisu::Attribute::Bold)
    end
  end

  describe "#get_cell" do
    it "gets a cell at valid coordinates" do
      buffer = Termisu::Buffer.new(10, 5)
      buffer.set_cell(4, 2, 'X')
      cell = buffer.get_cell(4, 2)
      cell.should_not be_nil
      cell.as(Termisu::Cell).grapheme.should eq("X")
    end

    it "returns nil for out of bounds" do
      buffer = Termisu::Buffer.new(10, 5)
      buffer.get_cell(-1, 2).should be_nil
      buffer.get_cell(10, 2).should be_nil
      buffer.get_cell(5, -1).should be_nil
      buffer.get_cell(5, 5).should be_nil
    end

    it "round-trips a styled wide grapheme through packed key storage" do
      buffer = Termisu::Buffer.new(10, 5)
      original = Termisu::Cell.new("中",
        fg: Termisu::Color.rgb(10, 20, 30),
        bg: Termisu::Color.ansi256(42),
        attr: Termisu::Attribute::Bold | Termisu::Attribute::Underline)
      buffer.set_cell(3, 2, "中", fg: original.fg, bg: original.bg, attr: original.attr)

      buffer.get_cell(3, 2).should eq(original)

      trail = buffer.get_cell(4, 2).as(Termisu::Cell)
      trail.continuation?.should be_true
      trail.grapheme.should eq("")
      trail.width.should eq(0u8)
    end
  end

  describe "#clear" do
    it "resets all cells to default" do
      buffer = Termisu::Buffer.new(10, 5)
      buffer.set_cell(3, 2, 'A', fg: Termisu::Color.green, bg: Termisu::Color.red)
      buffer.clear

      cell = buffer.get_cell(3, 2)
      cell.as(Termisu::Cell).grapheme.should eq(" ")
      cell.as(Termisu::Cell).fg.should eq(Termisu::Color.white)
      cell.as(Termisu::Cell).bg.should eq(Termisu::Color.default)
    end
  end

  describe "#invalidate" do
    it "forces full re-render on next render_to" do
      renderer = MockRenderer.new
      buffer = Termisu::Buffer.new(5, 2)

      # Initial render - sets content
      buffer.set_cell(0, 0, 'A')
      buffer.render_to(renderer)

      # Clear renderer and render again - no changes, should render nothing new
      renderer.clear
      buffer.render_to(renderer)
      renderer.write_calls.should be_empty

      # Invalidate and render again - should render the 'A' again
      renderer.clear
      buffer.invalidate
      buffer.render_to(renderer)
      # Write calls contain batched strings, check that 'A' is in one of them
      renderer.write_calls.any?(&.includes?('A')).should be_true
    end
  end

  describe "#render_to (diff-based rendering)" do
    it "keeps non-ASCII text local to live frames and cells during churn" do
      buffer = Termisu::Buffer.new(2, 1)
      other = Termisu::Buffer.new(1, 1)
      renderer = MockRenderer.new
      initial = Termisu::Cell.intern_count_for_spec
      other.set_cell(0, 0, "a\u0301")
      held = other.get_cell(0, 0).as(Termisu::Cell)
      other.set_cell(0, 0, "a\u0302")

      2.times do
        1024.times do |i|
          text = "a#{(0x300 + i // 32).chr}#{(0x300 + i % 32).chr}"
          buffer.set_cell(0, 0, text).should be_true
          buffer.get_cell(0, 0).as(Termisu::Cell).grapheme.should eq(text)
        end
        buffer.render_to(renderer)
        buffer.clear
      end

      Termisu::Cell.intern_count_for_spec.should eq(initial)
      held.grapheme.should eq("a\u0301")
      other.get_cell(0, 0).as(Termisu::Cell).grapheme.should eq("a\u0302")
      renderer.write_calls.should eq(["a\u031f\u031f"])
    end

    it "compares exact non-ASCII text at batch boundaries and after resize" do
      buffer = Termisu::Buffer.new(2, 1)
      renderer = MockRenderer.new
      buffer.set_cell(0, 0, "a\u0301")
      buffer.set_cell(1, 0, "b\u0301")
      buffer.render_to(renderer)
      renderer.write_calls.clear

      buffer.set_cell(0, 0, "a\u0302")
      buffer.set_cell(1, 0, "b\u0302")
      buffer.render_to(renderer)
      buffer.resize(3, 1)
      buffer.set_cell(1, 0, "b\u0301")
      buffer.set_cell(1, 0, "b\u0302")
      buffer.render_to(renderer)
      renderer.write_calls.should eq(["a\u0302b\u0302"])
    end

    it "only renders changed cells" do
      renderer = MockRenderer.new
      buffer = Termisu::Buffer.new(5, 3)

      # First render - set up initial state
      buffer.set_cell(2, 1, 'A')
      buffer.render_to(renderer)

      # Clear tracking for second render
      renderer.clear

      # Change a non-adjacent cell to force cursor move
      buffer.set_cell(0, 2, 'B')
      buffer.render_to(renderer)

      # Should only render 1 cell (the changed one)
      renderer.write_calls.should contain("B")
      renderer.move_calls.should contain({0, 2})
    end

    it "calls renderer.flush after rendering" do
      renderer = MockRenderer.new
      buffer = Termisu::Buffer.new(5, 3)

      buffer.render_to(renderer)
      renderer.flush_count.should eq(1)
    end

    it "renders colors for changed cells" do
      renderer = MockRenderer.new
      buffer = Termisu::Buffer.new(5, 3)

      buffer.set_cell(2, 1, 'X', fg: Termisu::Color.yellow, bg: Termisu::Color.magenta)
      buffer.render_to(renderer)

      renderer.fg_calls.should contain(Termisu::Color.yellow)
      renderer.bg_calls.should contain(Termisu::Color.magenta)
    end

    it "renders attributes for changed cells" do
      renderer = MockRenderer.new
      buffer = Termisu::Buffer.new(5, 3)

      buffer.set_cell(2, 1, 'B', attr: Termisu::Attribute::Bold)
      buffer.render_to(renderer)

      renderer.bold_count.should be > 0
    end

    it "batches consecutive cells with same styling" do
      renderer = MockRenderer.new
      buffer = Termisu::Buffer.new(10, 3)

      # Set 3 consecutive cells with same styling
      buffer.set_cell(2, 1, 'A', fg: Termisu::Color.green)
      buffer.set_cell(3, 1, 'B', fg: Termisu::Color.green)
      buffer.set_cell(4, 1, 'C', fg: Termisu::Color.green)
      buffer.render_to(renderer)

      # Clear and set up for diff test
      renderer.clear

      # Change same cells again
      buffer.set_cell(2, 1, 'X', fg: Termisu::Color.red)
      buffer.set_cell(3, 1, 'Y', fg: Termisu::Color.red)
      buffer.set_cell(4, 1, 'Z', fg: Termisu::Color.red)
      buffer.render_to(renderer)

      # Should batch into single write "XYZ"
      renderer.write_calls.should contain("XYZ")
      # Should only set color once (not 3 times)
      renderer.fg_calls.size.should eq(1)
      renderer.fg_calls[0].should eq(Termisu::Color.red)
    end

    it "splits batches when styling changes" do
      renderer = MockRenderer.new
      buffer = Termisu::Buffer.new(10, 3)

      # Set cells with different colors
      buffer.set_cell(2, 1, 'A', fg: Termisu::Color.green)
      buffer.set_cell(3, 1, 'B', fg: Termisu::Color.red) # Different color
      buffer.set_cell(4, 1, 'C', fg: Termisu::Color.red) # Same as B
      buffer.render_to(renderer)

      # Should have separate writes for different styles
      renderer.write_calls.should contain("A")
      renderer.write_calls.should contain("BC")
    end

    RenderFaultRenderer::Phase.each do |phase|
      it "fully retries the frame after a #{phase.to_s.downcase} failure" do
        renderer = RenderFaultRenderer.new(phase)
        buffer = Termisu::Buffer.new(4, 1)
        buffer.set_cell(0, 0, 'A', fg: Termisu::Color.red)
        buffer.set_cell(2, 0, 'B', fg: Termisu::Color.blue)

        expect_raises(Exception, "injected #{phase} failure") do
          buffer.render_to(renderer)
        end

        renderer.failed?.should be_true
        renderer.clear
        buffer.render_to(renderer)

        renderer.write_calls.sum(&.size).should eq(4)
        renderer.write_calls.join.should contain("A")
        renderer.write_calls.join.should contain("B")
        renderer.fg_calls.should contain(Termisu::Color.red)
      end
    end

    it "keeps an unchanged fast-path rewrite retryable after render failure" do
      renderer = RenderFaultRenderer.new(RenderFaultRenderer::Phase::Write)
      buffer = Termisu::Buffer.new(5, 1)
      combining = "e\u{301}"
      buffer.set_cell(0, 0, combining, fg: Termisu::Color.green).should be_true
      buffer.set_cell(2, 0, '中', attr: Termisu::Attribute::Bold).should be_true

      expect_raises(Exception, "injected Write failure") do
        buffer.render_to(renderer)
      end

      buffer.set_cell(0, 0, String.new(combining.to_slice), fg: Termisu::Color.green).should be_true
      buffer.set_cell(2, 0, '中', attr: Termisu::Attribute::Bold).should be_true
      renderer.clear
      buffer.render_to(renderer)

      renderer.write_calls.join.should contain(combining)
      renderer.write_calls.join.should contain("中")
    end

    it "clears stale cached attributes when retrying an unstyled frame" do
      renderer = CachedRenderFaultRenderer.new
      buffer = Termisu::Buffer.new(1, 1)
      buffer.set_cell(0, 0, 'A', attr: Termisu::Attribute::Bold)
      buffer.render_to(renderer)

      buffer.set_cell(0, 0, 'B', attr: Termisu::Attribute::None)
      renderer.fail_next_move = true
      expect_raises(Exception, "injected cached move failure") do
        buffer.render_to(renderer)
      end

      renderer.clear_writes
      buffer.render_to(renderer)

      renderer.writes.should contain("\e[0m")
      renderer.writes.should contain("B")
    end

    it "retries a wide cell and its continuation atomically after a write failure" do
      renderer = RenderFaultRenderer.new(RenderFaultRenderer::Phase::Write)
      buffer = Termisu::Buffer.new(4, 1)
      buffer.set_cell(0, 0, '中', fg: Termisu::Color.red)
      buffer.set_cell(2, 0, 'A')

      expect_raises(Exception, "injected Write failure") do
        buffer.render_to(renderer)
      end

      renderer.clear
      buffer.render_to(renderer)

      renderer.write_calls.join.should contain("中")
      renderer.write_calls.join.should contain("A")
      renderer.move_calls.should contain({0, 0})
    end
  end

  describe "#sync_to (full redraw)" do
    it "renders all cells regardless of changes" do
      renderer = MockRenderer.new
      buffer = Termisu::Buffer.new(3, 2)

      # Set one cell
      buffer.set_cell(1, 1, 'A')

      # First render
      buffer.render_to(renderer)

      # Clear tracking
      renderer.write_calls.clear

      # Sync should render all 6 cells (3x2)
      # With batching, cells with same style are batched together
      buffer.sync_to(renderer)

      # Total characters rendered should equal total cells
      total_chars = renderer.write_calls.sum(&.size)
      total_chars.should eq(6)
      renderer.flush_count.should eq(2) # render_to + sync_to
    end

    it "batches cells with same styling on sync" do
      renderer = MockRenderer.new
      buffer = Termisu::Buffer.new(5, 1)

      # All default cells - should batch into single write
      buffer.sync_to(renderer)

      # All 5 cells should be in a single batched write
      renderer.write_calls.size.should eq(1)
      renderer.write_calls[0].size.should eq(5)
    end

    it "leaves a failed full redraw retryable as a complete frame" do
      renderer = RenderFaultRenderer.new(RenderFaultRenderer::Phase::Write)
      buffer = Termisu::Buffer.new(3, 1)
      buffer.set_cell(1, 0, 'X', fg: Termisu::Color.red)

      expect_raises(Exception, "injected Write failure") do
        buffer.sync_to(renderer)
      end

      renderer.clear
      buffer.render_to(renderer)

      renderer.write_calls.sum(&.size).should eq(3)
      renderer.write_calls.join.should contain("X")
    end
  end

  describe "wide character rendering (WP4)" do
    it "does not drift cursor when rendering CJK characters in diff mode" do
      renderer = MockRenderer.new
      buffer = Termisu::Buffer.new(10, 1)

      # Write CJK character (width 2) at position 0
      buffer.set_cell(0, 0, '中')
      buffer.set_cell(2, 0, 'A')
      buffer.render_to(renderer)

      # The CJK character should be rendered as full grapheme.
      # Use write_calls.join to check substring presence.
      rendered_text = renderer.write_calls.join
      rendered_text.should contain("中")
      rendered_text.should contain("A")
    end

    it "does not drift cursor when rendering CJK characters in sync mode" do
      renderer = MockRenderer.new
      buffer = Termisu::Buffer.new(10, 1)

      buffer.set_cell(0, 0, '中')
      buffer.set_cell(2, 0, 'A')
      buffer.sync_to(renderer)

      rendered_text = renderer.write_calls.join
      rendered_text.should contain("中")
    end

    it "skips continuation cells in diff render (no grapheme emitted for trailing cell)" do
      renderer = MockRenderer.new
      buffer = Termisu::Buffer.new(10, 1)

      buffer.set_cell(0, 0, '中')
      buffer.render_to(renderer)

      # Continuation cell at col 1 should not produce a separate write.
      # Only the grapheme '中' and remaining default spaces should appear.
      rendered_text = renderer.write_calls.join
      rendered_text.should contain("中")
      # Verify '中' appears only once (no continuation cell writes)
      count = renderer.write_calls.count(&.includes?("中"))
      count.should eq(1)
    end

    it "skips continuation cells in sync render" do
      renderer = MockRenderer.new
      buffer = Termisu::Buffer.new(4, 1)

      buffer.set_cell(0, 0, '中') # Cols 0-1
      buffer.set_cell(2, 0, 'A') # Col 2
      # Col 3 is default space
      buffer.sync_to(renderer)

      rendered_text = renderer.write_calls.join
      # Should be: 中 + A + space = 4 visual columns but 3 graphemes written
      rendered_text.should contain("中")
      rendered_text.should contain("A")
    end

    it "does not start a diff batch at a continuation column" do
      renderer = MockRenderer.new
      buffer = Termisu::Buffer.new(10, 1)

      # Set up: styled wide char at col 5, default char at col 7
      buffer.set_cell(5, 0, '中', fg: Termisu::Color.red)
      buffer.set_cell(7, 0, 'X')
      buffer.render_to(renderer)

      # Now change only col 7 content (col 6 is unchanged continuation)
      renderer.clear
      buffer.set_cell(7, 0, 'Y')
      buffer.render_to(renderer)

      # The batch for 'Y' must start at col 7, NOT col 6 (continuation).
      # Verify that the move_cursor targets col 7.
      renderer.write_calls.join.should contain("Y")
      renderer.move_calls.should contain({7, 0})
    end

    it "handles styled wide glyph followed by changed default-style glyph without cursor drift" do
      renderer = MockRenderer.new
      buffer = Termisu::Buffer.new(10, 1)

      # Initial render: red wide char at 3, default 'Z' at 5
      buffer.set_cell(3, 0, '日', fg: Termisu::Color.red)
      buffer.set_cell(5, 0, 'Z')
      buffer.render_to(renderer)

      # Change only the default-style glyph at col 5
      renderer.clear
      buffer.set_cell(5, 0, 'W')
      buffer.render_to(renderer)

      # 'W' must render at col 5, not at col 4 (continuation column)
      renderer.write_calls.join.should contain("W")
      renderer.move_calls.should contain({5, 0})
    end

    it "correctly renders multiple consecutive wide chars without drift" do
      renderer = MockRenderer.new
      buffer = Termisu::Buffer.new(10, 1)

      # Three consecutive wide chars: cols 0-1, 2-3, 4-5
      buffer.set_cell(0, 0, '中')
      buffer.set_cell(2, 0, '日')
      buffer.set_cell(4, 0, '本')
      buffer.render_to(renderer)

      rendered_text = renderer.write_calls.join
      rendered_text.should contain("中")
      rendered_text.should contain("日")
      rendered_text.should contain("本")
    end

    it "sync_to correctly advances cursor past wide chars" do
      renderer = MockRenderer.new
      buffer = Termisu::Buffer.new(6, 1)

      # Wide at 0, narrow at 2, wide at 3, narrow at 5
      buffer.set_cell(0, 0, '中')
      buffer.set_cell(2, 0, 'A')
      buffer.set_cell(3, 0, '日')
      buffer.set_cell(5, 0, 'B')
      buffer.sync_to(renderer)

      rendered_text = renderer.write_calls.join
      rendered_text.should contain("中")
      rendered_text.should contain("A")
      rendered_text.should contain("日")
      rendered_text.should contain("B")
    end

    it "diff-renders a replacement wide grapheme at the same cell" do
      renderer = MockRenderer.new
      buffer = Termisu::Buffer.new(10, 1)

      buffer.set_cell(0, 0, '中')
      buffer.render_to(renderer)
      renderer.clear

      buffer.set_cell(0, 0, '好')
      buffer.render_to(renderer)

      rendered_text = renderer.write_calls.join
      rendered_text.should contain("好")
      rendered_text.should_not contain("中")
    end

    it "diff-renders an ASCII overwrite of a wide cell without resurrecting the old grapheme" do
      renderer = MockRenderer.new
      buffer = Termisu::Buffer.new(10, 1)

      buffer.set_cell(0, 0, '中')
      buffer.render_to(renderer)
      renderer.clear

      buffer.set_cell(0, 0, 'A')
      buffer.render_to(renderer)

      rendered_text = renderer.write_calls.join
      rendered_text.should contain("A")
      rendered_text.should_not contain("中")
      buffer.get_cell(0, 0).as(Termisu::Cell).grapheme.should eq("A")
      buffer.get_cell(1, 0).as(Termisu::Cell).grapheme.should eq(" ")
    end

    it "diff-renders both edges of a row damage range spanning unchanged cells" do
      renderer = MockRenderer.new
      buffer = Termisu::Buffer.new(10, 1)

      buffer.set_cell(1, 0, 'L')
      buffer.set_cell(8, 0, '中', fg: Termisu::Color.red)
      buffer.render_to(renderer)
      renderer.clear

      # Damage the row at both extremes; cols 2..7 stay unchanged.
      buffer.set_cell(1, 0, 'X')
      buffer.set_cell(8, 0, '日', fg: Termisu::Color.red)
      buffer.render_to(renderer)

      rendered_text = renderer.write_calls.join
      rendered_text.should contain("X")
      rendered_text.should contain("日")
      rendered_text.should_not contain("L")
      rendered_text.should_not contain("中")
      # Unchanged middle cells break the batch: each edge starts its own batch.
      renderer.move_calls.should contain({1, 0})
      renderer.move_calls.should contain({8, 0})
    end
  end

  describe "#resize" do
    it "rejects negative dimensions without changing the buffer" do
      buffer = Termisu::Buffer.new(5, 3)
      buffer.set_cell(2, 1, 'A')

      [{-1, 0}, {0, -1}, {-2, -3}, {Int32::MIN, 2}, {2, Int32::MIN}].each do |width, height|
        expect_raises(ArgumentError) { buffer.resize(width, height) }
        {buffer.width, buffer.height}.should eq({5, 3})
        buffer.get_cell(2, 1).as(Termisu::Cell).grapheme.should eq("A")
      end
    end

    it "allows zero dimensions and subsequent growth" do
      buffer = Termisu::Buffer.new(2, 2)
      [{0, 2}, {2, 0}, {0, 0}].each do |width, height|
        buffer.resize(width, height)
        {buffer.width, buffer.height}.should eq({width, height})
        buffer.get_cell(0, 0).should be_nil
      end
      buffer.resize(2, 2)
      buffer.set_cell(1, 1, 'A').should be_true
    end

    it "preserves existing content when growing" do
      buffer = Termisu::Buffer.new(5, 3)
      buffer.set_cell(2, 1, 'A')

      buffer.resize(10, 5)

      buffer.width.should eq(10)
      buffer.height.should eq(5)

      # Old content preserved
      cell = buffer.get_cell(2, 1)
      cell.as(Termisu::Cell).grapheme.should eq("A")

      # New area has default cells
      new_cell = buffer.get_cell(8, 4)
      new_cell.as(Termisu::Cell).grapheme.should eq(" ")
    end

    it "preserves existing content when shrinking" do
      buffer = Termisu::Buffer.new(10, 5)
      buffer.set_cell(2, 1, 'B')
      buffer.set_cell(8, 4, 'X') # Will be lost

      buffer.resize(5, 3)

      buffer.width.should eq(5)
      buffer.height.should eq(3)

      # Content within new bounds preserved
      cell = buffer.get_cell(2, 1)
      cell.as(Termisu::Cell).grapheme.should eq("B")

      # Content outside new bounds inaccessible
      buffer.get_cell(8, 4).should be_nil
    end

    it "does nothing if size unchanged" do
      buffer = Termisu::Buffer.new(10, 5)
      buffer.set_cell(3, 2, 'C')

      buffer.resize(10, 5)

      buffer.width.should eq(10)
      buffer.height.should eq(5)

      cell = buffer.get_cell(3, 2)
      cell.as(Termisu::Cell).grapheme.should eq("C")
    end
  end

  describe "wide character write semantics" do
    it "creates leading cell with width 2 and continuation cell" do
      buffer = Termisu::Buffer.new(10, 2)
      buffer.set_cell(5, 0, '中')

      lead = buffer.get_cell(5, 0)
      trail = buffer.get_cell(6, 0)

      lead.should_not be_nil
      trail.should_not be_nil

      lead.as(Termisu::Cell).grapheme.should eq("中")
      lead.as(Termisu::Cell).width.should eq(2u8)
      lead.as(Termisu::Cell).continuation?.should be_false

      trail.as(Termisu::Cell).grapheme.should eq("")
      trail.as(Termisu::Cell).width.should eq(0u8)
      trail.as(Termisu::Cell).continuation?.should be_true
    end

    it "rejects wide character at last column" do
      buffer = Termisu::Buffer.new(10, 2)

      # Width 2 character at column 9 (last column) cannot fit
      buffer.set_cell(9, 0, '中').should be_false

      # Column should remain default
      cell = buffer.get_cell(9, 0)
      cell.as(Termisu::Cell).grapheme.should eq(" ")
    end

    it "rejects wide character at column width-1" do
      buffer = Termisu::Buffer.new(80, 24)

      # Width 2 character at column 79 (last column) cannot fit
      buffer.set_cell(79, 0, '中').should be_false
    end

    it "accepts wide character with room for continuation" do
      buffer = Termisu::Buffer.new(10, 2)

      # Width 2 character at column 8 has room for continuation at 9
      buffer.set_cell(8, 0, '中').should be_true

      lead = buffer.get_cell(8, 0)
      trail = buffer.get_cell(9, 0)

      lead.as(Termisu::Cell).width.should eq(2u8)
      trail.as(Termisu::Cell).continuation?.should be_true
    end
  end

  describe "overlap clearing" do
    it "clears wide cell continuation when overwriting leading cell" do
      buffer = Termisu::Buffer.new(10, 2)
      buffer.set_cell(5, 0, '中')

      # Overwrite leading cell with narrow
      buffer.set_cell(5, 0, 'A')

      cell = buffer.get_cell(6, 0)
      cell.as(Termisu::Cell).continuation?.should be_false
      cell.as(Termisu::Cell).grapheme.should eq(" ")
    end

    it "clears owner when writing into continuation cell" do
      buffer = Termisu::Buffer.new(10, 2)
      buffer.set_cell(5, 0, '中')

      # Write into the continuation cell
      buffer.set_cell(6, 0, 'X')

      # Leading cell should be cleared
      lead = buffer.get_cell(5, 0)
      lead.as(Termisu::Cell).grapheme.should eq(" ")
      lead.as(Termisu::Cell).width.should eq(1u8)
    end

    it "clears continuation when writing narrow overlapping next position" do
      buffer = Termisu::Buffer.new(10, 2)
      buffer.set_cell(5, 0, '中')

      # Write narrow character that overlaps the continuation
      buffer.set_cell(6, 0, 'B')

      # Leading cell should remain, but its continuation is cleared
      # This leaves an orphan leading cell, which is then handled
      lead = buffer.get_cell(5, 0)
      trail = buffer.get_cell(6, 0)

      lead.as(Termisu::Cell).grapheme.should eq(" ")
      trail.as(Termisu::Cell).grapheme.should eq("B")
    end

    it "clears orphan continuation when wide-over-wide overwrite overlaps leading cell (BUG-008)" do
      buffer = Termisu::Buffer.new(10, 2)

      # Write wide at position 6 (leads at 6, continuation at 7)
      buffer.set_cell(6, 0, '中')

      # Write wide at position 5 (leads at 5, continuation at 6)
      # This overwrites the leading cell of the previous wide char at 6
      buffer.set_cell(5, 0, '日')

      # Position 5 should be new wide char leading
      lead5 = buffer.get_cell(5, 0)
      lead5.as(Termisu::Cell).grapheme.should eq("日")
      lead5.as(Termisu::Cell).width.should eq(2u8)

      # Position 6 should be continuation of new wide char
      trail6 = buffer.get_cell(6, 0)
      trail6.as(Termisu::Cell).continuation?.should be_true

      # Position 7 should NOT be orphan continuation (must be default)
      cell7 = buffer.get_cell(7, 0)
      cell7.as(Termisu::Cell).grapheme.should eq(" ")
      cell7.as(Termisu::Cell).continuation?.should be_false
      cell7.as(Termisu::Cell).width.should eq(1u8)
    end

    it "clears orphan continuation when wide-over-wide overwrite overlaps continuation cell (BUG-008)" do
      buffer = Termisu::Buffer.new(10, 2)

      # Write wide at position 5 (leads at 5, continuation at 6)
      buffer.set_cell(5, 0, '中')

      # Write narrow at position 7
      buffer.set_cell(7, 0, 'X')

      # Write wide at position 6 (leads at 6, continuation at 7)
      # Position 7 has narrow 'X', not a wide lead, so no x+2 to clear
      buffer.set_cell(6, 0, '日')

      # Position 5 (old wide lead) should be cleared
      cell5 = buffer.get_cell(5, 0)
      cell5.as(Termisu::Cell).grapheme.should eq(" ")
      cell5.as(Termisu::Cell).width.should eq(1u8)

      # Position 6 should be new wide char leading
      lead6 = buffer.get_cell(6, 0)
      lead6.as(Termisu::Cell).grapheme.should eq("日")
      lead6.as(Termisu::Cell).width.should eq(2u8)

      # Position 7 should be continuation of new wide char
      trail7 = buffer.get_cell(7, 0)
      trail7.as(Termisu::Cell).continuation?.should be_true
    end
  end

  describe "clear and occupancy invariants" do
    it "clear removes all content including continuation cells" do
      buffer = Termisu::Buffer.new(10, 2)
      buffer.set_cell(5, 0, '中')
      buffer.set_cell(7, 0, '日')

      buffer.clear

      10.times do |i|
        cell = buffer.get_cell(i, 0)
        cell.as(Termisu::Cell).grapheme.should eq(" ")
        cell.as(Termisu::Cell).width.should eq(1u8)
        cell.as(Termisu::Cell).continuation?.should be_false
      end
    end

    it "clear produces only default cells (no orphans)" do
      buffer = Termisu::Buffer.new(20, 5)
      buffer.set_cell(5, 2, '中')

      buffer.clear

      # Verify no orphan continuation cells exist
      20.times do |x|
        5.times do |y|
          cell = buffer.get_cell(x, y)
          cell.as(Termisu::Cell).continuation?.should be_false
        end
      end
    end
  end

  describe "resize and occupancy invariants" do
    it "removes orphan continuation cells when shrinking width" do
      buffer = Termisu::Buffer.new(10, 2)
      buffer.set_cell(8, 0, '中') # Wide cell at 8, continuation at 9

      buffer.resize(8, 2)

      # Continuation at position 9 is gone (out of bounds)
      # Leading cell at 8 should be default (cannot be wide without continuation)
      cell = buffer.get_cell(7, 0) # Column 7 was originally position 8
      cell.as(Termisu::Cell).grapheme.should eq(" ")
    end

    it "redraws a clipped wide cell restored before the next render" do
      buffer = Termisu::Buffer.new(10, 1)
      renderer = MockRenderer.new
      buffer.set_cell(8, 0, '中')
      buffer.render_to(renderer)
      renderer.write_calls.clear

      buffer.resize(9, 1)
      buffer.resize(10, 1)
      buffer.set_cell(8, 0, '中').should be_true
      buffer.render_to(renderer)

      renderer.write_calls.should eq(["中"])
      buffer.@front_keys.should eq(buffer.@back_keys)
    end

    it "erases the previous frame when shrinking clips a staged wide cell" do
      buffer = Termisu::Buffer.new(10, 1)
      renderer = MockRenderer.new
      buffer.set_cell(8, 0, 'X')
      buffer.render_to(renderer)
      renderer.write_calls.should eq(["X"])
      renderer.write_calls.clear
      renderer.move_calls.clear

      buffer.set_cell(8, 0, '中').should be_true
      buffer.resize(9, 1)
      buffer.render_to(renderer)

      renderer.move_calls.should contain({8, 0})
      renderer.write_calls.should eq([" "])
    end

    it "removes wide cells at new last column" do
      buffer = Termisu::Buffer.new(10, 2)
      buffer.set_cell(8, 0, '中') # Wide at 8, continuation at 9

      buffer.resize(9, 2)

      # Wide cell at column 8 cannot have continuation (new last column)
      # Should be replaced with default
      cell = buffer.get_cell(8, 0)
      cell.as(Termisu::Cell).width.should eq(1u8)
      cell.as(Termisu::Cell).grapheme.should eq(" ")
    end

    it "preserves valid wide cells when growing" do
      buffer = Termisu::Buffer.new(5, 2)
      buffer.set_cell(3, 0, '中')

      buffer.resize(10, 2)

      lead = buffer.get_cell(3, 0)
      trail = buffer.get_cell(4, 0)

      lead.as(Termisu::Cell).width.should eq(2u8)
      trail.as(Termisu::Cell).continuation?.should be_true
    end

    it "produces no orphan continuation cells after resize" do
      buffer = Termisu::Buffer.new(10, 5)

      # Create some wide cells
      buffer.set_cell(2, 0, '中')
      buffer.set_cell(5, 2, '日')

      buffer.resize(8, 3)

      # Verify no orphan continuation cells exist
      8.times do |x|
        3.times do |y|
          cell = buffer.get_cell(x, y)
          if cell.as(Termisu::Cell).continuation?
            # Must have a valid leading cell
            if x > 0
              lead = buffer.get_cell(x - 1, y)
              lead.as(Termisu::Cell).width.should eq(2u8)
            end
          end
        end
      end
    end
  end
end
