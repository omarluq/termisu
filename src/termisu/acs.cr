# Per-terminal encoder. Only the outgoing batch contains charset switches;
# the buffer continues to compare and measure the original graphemes.
class Termisu::ACS
  private GLYPHS = {'j' => "┘", 'k' => "┐", 'l' => "┌", 'm' => "└", 'n' => "┼",
                    'q' => "─", 't' => "├", 'u' => "┤", 'v' => "┴", 'w' => "┬", 'x' => "│"}

  getter leave : String
  @active = false
  @initialized = false

  def self.build(caps : Hash(String, String)) : ACS?
    bytes = caps["acsc"]?.try(&.to_slice) || return nil
    return nil if bytes.size.odd?
    enter = caps["smacs"]? || return nil
    leave = caps["rmacs"]? || return nil
    enable = caps.fetch("enacs", "")
    # Only accept known charset controls, not arbitrary commands or SGR changes.
    return nil unless { {"\e(0", "\e(B"}, {"\x0e", "\x0f"} }.includes?({enter, leave})
    return nil unless {"", "\e)0", "\e(B\e)0"}.includes?(enable)

    mapping = {} of String => UInt8
    bytes.each_slice(2) do |pair|
      glyph = GLYPHS[pair[0].chr]? || next
      # A lone legacy code-page byte would corrupt the UTF-8 output stream.
      next unless 0x20 <= pair[1] <= 0x7e
      return nil if mapping.has_key?(glyph)
      mapping[glyph] = pair[1]
    end
    new(mapping, enter, leave, enable) unless mapping.empty?
  end

  private def initialize(@mapping : Hash(String, UInt8), @enter : String, @leave : String, @enable : String)
  end

  def reset : Nil
    @initialized = @active = false
  end

  def append(io : IO, grapheme : String) : Nil
    if byte = @mapping[grapheme]?
      unless @active
        io << @enable unless @initialized
        io << @enter
        @initialized = @active = true
      end
      io.write_byte(byte)
    else
      finish(io)
      io << grapheme
    end
  end

  def finish(io : IO) : Nil
    return unless @active
    io << @leave
    @active = false
  end
end
