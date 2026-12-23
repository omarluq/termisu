# Underline variants are mutually exclusive. Single is also Attribute::Underline.
enum Termisu::UnderlineStyle : UInt8
  None
  Single
  Double
  Curly
  Dotted
  Dashed
end

struct Termisu::Cell
  # Extended keys preserve the grapheme, width, continuation and attribute fields.
  # Compress fg/bg to 25 bits each, freeing bits 66..83. Together with 119..127
  # that leaves 27 bits for five styles times (2^24 RGB + 9 ANSI8 + 257 ANSI256).
  # A nonzero high field distinguishes this layout from every legacy key.
  private RGB_COUNT    = 1_u128 << 24
  private COLOR_COUNT  = RGB_COUNT + 9 + 257
  private COMPACT_MASK = (1_u128 << 25) - 1
  private LOW_MASK     = (1_u128 << 18) - 1

  private def self.compact_color(color : Color) : UInt128
    case color.mode
    in .rgb?     then color.r.to_u128 << 16 | color.g.to_u128 << 8 | color.b.to_u128
    in .ansi8?   then RGB_COUNT + (color.index + 1).to_u128
    in .ansi256? then RGB_COUNT + 9 + (color.index + 1).to_u128
    end
  end

  private def self.expand_color(code : UInt128) : Color
    if code < RGB_COUNT
      Color.rgb((code >> 16).to_u8!, (code >> 8).to_u8!, code.to_u8!)
    elsif code < RGB_COUNT + 9
      Color.ansi8((code - RGB_COUNT).to_i - 1)
    else
      Color.ansi256((code - RGB_COUNT).to_i - 10)
    end
  end

  private def self.extended_style(fg : Color, bg : Color, attr : Attribute, style : UnderlineStyle, color : Color) : UInt128
    decoration = (style.value.to_u128 - 1) * COLOR_COUNT + compact_color(color)
    key = attr.value.to_u128
    key |= compact_color(fg) << 16
    key |= compact_color(bg) << 41
    key |= (decoration & LOW_MASK) << 66
    key | (((decoration >> 18) + 1) << 119)
  end

  protected def self.key_underline(key : UInt128) : Tuple(UnderlineStyle, Color)
    high = key >> 119
    if high.zero?
      style = key_attr(key).underline? ? UnderlineStyle::Single : UnderlineStyle::None
      return {style, Color.default}
    end
    decoration = ((high - 1) << 18) | ((key >> 66) & LOW_MASK)
    style, color = decoration.divmod(COLOR_COUNT)
    {UnderlineStyle.new(style.to_u8 + 1), expand_color(color)}
  end
end
