require "../src/termisu"

# Interactive showcase demonstrating all Termisu features.
private def draw_header(termisu, width, height)
  title = "    TERMISU SHOWCASE    "
  box_x = [(width - title.size - 2) // 2, 0].max
  # ACS maps single-line borders only. Keep the original double border by default.
  box = if termisu.acs?
          {"┌" + "─" * title.size + "┐", "│#{title}│", "└" + "─" * title.size + "┘"}
        else
          {"╔" + "═" * title.size + "╗", "║#{title}║", "╚" + "═" * title.size + "╝"}
        end
  box.each_with_index do |line, row|
    label(termisu, box_x, row, line, fg: Termisu::Color.cyan, attr: Termisu::Attribute::Bold)
  end

  subtitle = "Pure Crystal Terminal UI Library | #{width}x#{height} | "
  repo = "Termisu on GitHub"
  link = Termisu::Hyperlink.new("https://github.com/omarluq/termisu", id: "termisu")
  start_x = [(width - subtitle.size - repo.size) // 2, 0].max
  label(termisu, start_x, 3, subtitle, fg: Termisu::Color.ansi256(245))
  label(termisu, start_x + subtitle.size, 3, repo, link: link,
    fg: Termisu::Color.cyan, attr: Termisu::Attribute::Underline)
end

private def sunset
  rgb = IO::Memory.new
  12.times do |y|
    16.times do |x|
      if (x - 8)**2 + (y - 5)**2 <= 16
        rgb.write(Bytes[255, 240, 160])
      elsif y >= 8
        rgb.write(Bytes[0, 64, 128])
      else
        rgb.write(Bytes[(32 + y * 30).to_u8, 32, 96])
      end
    end
  end
  Termisu::Graphics::Image.new(16, 12, rgb.to_slice)
end

private def place_sunset(termisu, image, x, y, columns, rows)
  return termisu.delete_image(0) if columns <= 0 || rows <= 0

  protocol = case ENV["TERMISU_SHOWCASE_IMAGE"]?
             when nil     then Termisu::Graphics::Protocol.resolve
             when "kitty" then Termisu::Graphics::Protocol::Kitty
             when /\Asixel:([1-9][0-9]?)x([1-9][0-9]?)\z/
               pixels = {$1.to_i, $2.to_i}
               Termisu::Graphics::Protocol::Sixel
             else Termisu::Graphics::Protocol::Text
             end
  termisu.place_image(0, image, x: x, y: y, columns: columns, rows: rows,
    protocol: protocol, cell_pixels: pixels)
end

private def draw_palette(termisu, width, status_y, auto_color, image)
  y = 5

  # Content width for centering sections
  content_width = 64
  margin = [(width - content_width) // 2, 0].max

  # --- ANSI-8 Colors (Basic 8) ---
  label = "ANSI-8 Colors:"
  label.each_char_with_index do |char, idx|
    termisu.set_cell(margin + idx, y, char, fg: Termisu::Color.yellow)
  end
  y += 1

  ansi8_colors = [
    {Termisu::Color.black, "Blk"},
    {Termisu::Color.red, "Red"},
    {Termisu::Color.green, "Grn"},
    {Termisu::Color.yellow, "Yel"},
    {Termisu::Color.blue, "Blu"},
    {Termisu::Color.magenta, "Mag"},
    {Termisu::Color.cyan, "Cyn"},
    {Termisu::Color.white, "Wht"},
  ]

  col_x = margin
  ansi8_colors.each do |color, name|
    termisu.set_cell(col_x, y, ' ', bg: color)
    termisu.set_cell(col_x + 1, y, ' ', bg: color)
    name.each_char_with_index do |char, idx|
      termisu.set_cell(col_x + 3 + idx, y, char, fg: color)
    end
    col_x += 8
  end
  y += 2

  # --- ANSI-256 Bright Colors (8-15) ---
  label = "Bright Colors:"
  label.each_char_with_index do |char, idx|
    termisu.set_cell(margin + idx, y, char, fg: Termisu::Color.yellow)
  end
  y += 1

  bright_colors = [
    {Termisu::Color.bright_black, "Blk"},
    {Termisu::Color.bright_red, "Red"},
    {Termisu::Color.bright_green, "Grn"},
    {Termisu::Color.bright_yellow, "Yel"},
    {Termisu::Color.bright_blue, "Blu"},
    {Termisu::Color.bright_magenta, "Mag"},
    {Termisu::Color.bright_cyan, "Cyn"},
    {Termisu::Color.bright_white, "Wht"},
  ]

  col_x = margin
  bright_colors.each do |color, name|
    termisu.set_cell(col_x, y, ' ', bg: color)
    termisu.set_cell(col_x + 1, y, ' ', bg: color)
    name.each_char_with_index do |char, idx|
      termisu.set_cell(col_x + 3 + idx, y, char, fg: color)
    end
    col_x += 8
  end
  y += 2

  # --- Text Attributes ---
  label = "Text Attributes:"
  label.each_char_with_index do |char, idx|
    termisu.set_cell(margin + idx, y, char, fg: Termisu::Color.yellow)
  end
  y += 1

  attributes = [
    {"Normal", Termisu::Attribute::None},
    {"Bold", Termisu::Attribute::Bold},
    {"Underline", Termisu::Attribute::Underline},
    {"Reverse", Termisu::Attribute::Reverse},
    {"Dim", Termisu::Attribute::Dim},
    {"Italic", Termisu::Attribute::Italic},
    {"Strike", Termisu::Attribute::Strikethrough},
  ]

  col_x = margin
  attributes.each do |name, attr|
    name.each_char_with_index do |char, idx|
      termisu.set_cell(col_x + idx, y, char, fg: Termisu::Color.white, attr: attr)
    end
    col_x += name.size + 2
  end
  draw_underlines(termisu, margin, y + 1)
  y += 2

  # Combined attributes
  label = "Combined: "
  label.each_char_with_index do |char, idx|
    termisu.set_cell(margin + idx, y, char, fg: Termisu::Color.yellow)
  end
  col_x = margin + label.size

  combined = "Bold+Underline"
  combined.each_char_with_index do |char, idx|
    termisu.set_cell(col_x + idx, y, char, fg: Termisu::Color.green,
      attr: Termisu::Attribute::Bold | Termisu::Attribute::Underline)
  end
  col_x += combined.size + 3

  combined = "Dim+Italic"
  combined.each_char_with_index do |char, idx|
    termisu.set_cell(col_x + idx, y, char, fg: Termisu::Color.cyan,
      attr: Termisu::Attribute::Dim | Termisu::Attribute::Cursive)
  end
  y += 2

  # Reserve six rows for the indexed palette and seven for the RGB gradient.
  if y + 6 + 7 <= status_y
    # --- ANSI-256 Palette ---
    label = "ANSI-256 Palette:"
    label.each_char_with_index do |char, idx|
      termisu.set_cell(margin + idx, y, char, fg: Termisu::Color.yellow)
    end
    y += 1

    # Standard 16 colors
    16.times do |idx|
      termisu.set_cell(margin + idx * 2, y, ' ', bg: Termisu::Color.ansi256(idx))
      termisu.set_cell(margin + idx * 2 + 1, y, ' ', bg: Termisu::Color.ansi256(idx))
    end
    y += 1

    # 6x6x6 cube (show 2 rows)
    36.times do |col|
      termisu.set_cell(margin + col, y, ' ', bg: Termisu::Color.ansi256(16 + col))
    end
    y += 1
    36.times do |col|
      termisu.set_cell(margin + col, y, ' ', bg: Termisu::Color.ansi256(16 + 36 + col))
    end
    y += 1

    # Grayscale (using dedicated grayscale method)
    24.times do |level|
      color = Termisu::Color.grayscale(level)
      termisu.set_cell(margin + level * 2, y, '█', fg: color)
      termisu.set_cell(margin + level * 2 + 1, y, '█', fg: color)
    end
    y += 2
  end

  # --- RGB Gradient (6 rows - full HSV spectrum) ---
  label = "RGB TrueColor (16.7M colors):   [C] #{auto_color ? "Auto" : "Fixed"}: #{termisu.color_depth}"
  label.each_char_with_index do |char, idx|
    termisu.set_cell(margin + idx, y, char, fg: Termisu::Color.yellow)
  end
  y += 1

  # Full HSV color space: hue across columns, brightness down rows
  gradient_width = [64, width - margin * 2].min
  if image
    place_sunset(termisu, image, margin, y, Math.min(16, gradient_width), Math.min(6, status_y - y))
  end
  [6, status_y - y].min.times do |row|
    brightness = 1.0 - (row * 0.15) # 100% down to 25%
    gradient_width.times do |idx|
      # HSV to RGB conversion (saturation=1, varying brightness)
      hue = (idx.to_f / gradient_width) * 360
      h_section = (hue / 60).to_i % 6
      f = (hue / 60) - h_section
      v = (255 * brightness).to_i
      p = 0
      q = (v * (1 - f)).to_i
      t = (v * f).to_i

      r, g, b = case h_section
                when 0 then {v, t, p}
                when 1 then {q, v, p}
                when 2 then {p, v, t}
                when 3 then {p, q, v}
                when 4 then {t, p, v}
                else        {v, p, q}
                end

      termisu.set_cell(margin + idx, y + row, '█', fg: Termisu::Color.rgb(r, g, b))
    end
  end
  y += 7

  return if y + 2 > status_y

  # --- Color Conversions (from colors.cr) ---
  label = "Color Conversion: RGB→ANSI256→ANSI8"
  label.each_char_with_index do |char, idx|
    termisu.set_cell(margin + idx, y, char, fg: Termisu::Color.yellow)
  end
  y += 1

  rgb_color = Termisu::Color.rgb(255, 128, 64)
  ansi256_color = rgb_color.to_ansi256
  ansi8_color = rgb_color.to_ansi8

  # Original RGB
  "RGB:".each_char_with_index { |char, idx| termisu.set_cell(margin + idx, y, char, fg: Termisu::Color.white) }
  6.times { |idx| termisu.set_cell(margin + 5 + idx, y, '█', fg: rgb_color) }

  # ANSI-256
  "256:".each_char_with_index { |char, idx| termisu.set_cell(margin + 14 + idx, y, char, fg: Termisu::Color.white) }
  6.times { |idx| termisu.set_cell(margin + 19 + idx, y, '█', fg: ansi256_color) }

  # ANSI-8
  "8:".each_char_with_index { |char, idx| termisu.set_cell(margin + 28 + idx, y, char, fg: Termisu::Color.white) }
  6.times { |idx| termisu.set_cell(margin + 31 + idx, y, '█', fg: ansi8_color) }
  y += 2

  return if y + 3 > status_y

  # --- Hex Colors (from colors.cr) ---
  label = "Hex Colors:"
  label.each_char_with_index do |char, idx|
    termisu.set_cell(margin + idx, y, char, fg: Termisu::Color.yellow)
  end
  y += 1

  hex_colors = ["#FF0000", "#00FF00", "#0000FF", "#FFFF00", "#FF00FF", "#00FFFF"]
  hex_colors.each_with_index do |hex, idx|
    color = Termisu::Color.from_hex(hex)
    4.times { |index| termisu.set_cell(margin + idx * 10 + index, y, '█', fg: color) }
    hex.each_char_with_index do |char, char_idx|
      termisu.set_cell(margin + idx * 10 + char_idx, y + 1, char, fg: Termisu::Color.ansi256(245))
    end
  end
  y += 3

  return if y + 2 > status_y

  # --- Background Colors ---
  label = "Background Colors:"
  label.each_char_with_index do |char, idx|
    termisu.set_cell(margin + idx, y, char, fg: Termisu::Color.yellow)
  end
  y += 1

  text = "Text on colored backgrounds"
  text.each_char_with_index do |char, col|
    bg_color = Termisu::Color.ansi256(16 + (col * 7) % 216)
    termisu.set_cell(margin + col, y, char, fg: Termisu::Color.white, bg: bg_color)
  end
  y += 2
end

private def label(termisu, x, y, text, **style)
  text.each_grapheme do |grapheme|
    value = grapheme.to_s
    termisu.set_cell(x, y, value, **style)
    x += Termisu::UnicodeWidth.grapheme_width(value)
  end
end

private def draw_underlines(termisu, x, y)
  col = x
  {Termisu::UnderlineStyle::Double, Termisu::UnderlineStyle::Curly,
   Termisu::UnderlineStyle::Dotted, Termisu::UnderlineStyle::Dashed}.each_with_index do |style, idx|
    label(termisu, col, y, style.to_s, underline_style: style,
      underline_color: Termisu::Color.ansi256(45 + idx * 40))
    col += style.to_s.size + 3
  end
end

private def draw_showcase(termisu, auto_color, image)
  width, height = termisu.size
  termisu.clear
  draw_header(termisu, width, height)
  status_y = [height - 5, 0].max
  draw_palette(termisu, width, status_y, auto_color, image)
  margin = [(width - 64) // 2, 0].max
  (status_y...height).each { |row| width.times { |col| termisu.set_cell(col, row, ' ') } }
  box = termisu.acs? ? "ACS on" : "Unicode"
  hint = "Press 'q' to quit | B: #{box} | C: color | g: image #{image ? "on" : "off"} | Focus"
  label(termisu, margin, height - 1, hint, fg: Termisu::Color.ansi256(245))
  {width, margin, status_y}
end

private def shortcut(event)
  return if event.ctrl? || event.alt? || event.meta?
  event.char.try(&.downcase)
end

private def key_label(event)
  return "Key: #{event.key}" unless char = event.char
  code = char.ord
  value = code < 128 ? "byte=#{code}" : "codepoint=#{code}"
  "Key: #{char.inspect}  #{value}  hex=0x#{code.to_s(16).upcase.rjust(2, '0')}"
end

termisu = Termisu.new
begin
  termisu.enable_focus_tracking
  termisu.extended_underlines = true
  auto_color = false
  image = nil
  width, margin, status_y = draw_showcase(termisu, auto_color, image)
  frame = 0
  focus = "waiting"
  spinners = ['⠋', '⠙', '⠹', '⠸', '⠼', '⠴', '⠦', '⠧', '⠇', '⠏']
  termisu.render
  loop do
    message = nil
    case event = termisu.poll_event(100)
    when Termisu::Event::Resize
      width, margin, status_y = draw_showcase(termisu, auto_color, image)
    when Termisu::Event::Focus
      focus = event.focused? ? "gained" : "lost"
      message = "Focus #{focus}"
    when Termisu::Event::Key
      break if event.ctrl_c?
      case shortcut(event)
      when 'q'
        break
      when 'b'
        termisu.acs = !termisu.acs?
        draw_showcase(termisu, auto_color, image)
      when 'c'
        auto_color = !auto_color
        termisu.color_depth = auto_color ? Termisu::ColorDepth::Auto : Termisu::ColorDepth::RGB
        draw_showcase(termisu, auto_color, image)
      when 'g'
        if event.char == 'g' && event.modifiers.none?
          image = image ? nil : sunset
          termisu.delete_image(0) unless image
          draw_showcase(termisu, auto_color, image)
        end
      end
      message = key_label(event)
    end

    # Scroll only the event history, leaving the palette and controls fixed.
    if message && status_y + 3 < termisu.size[1] - 1
      termisu.scroll_rows(top: status_y + 1, bottom: status_y + 3, lines: 1)
      label(termisu, margin, status_y + 3, message, fg: Termisu::Color.magenta, attr: Termisu::Attribute::Bold)
    end
    # Update animation
    frame += 1
    spinner = spinners[frame % spinners.size]

    # Clear and redraw status line
    60.times { |col| termisu.set_cell(margin + col, status_y, ' ') }

    status = "#{spinner} Running...  Focus: #{focus}  Frame #{frame}"
    status.each_char_with_index do |char, col|
      termisu.set_cell(margin + col, status_y, char, fg: Termisu::Color.green)
    end

    # Color cycling dots
    3.times do |dot|
      color_idx = ((frame * 3) + (dot * 72)) % 216 + 16
      termisu.set_cell(width - 4 + dot, status_y, '●', fg: Termisu::Color.ansi256(color_idx))
    end

    termisu.render
  end

  # Animated goodbye (from demo.cr)
  termisu.delete_image(0) if image
  termisu.clear
  width, height = termisu.size
  goodbye = "Thanks for trying Termisu! Goodbye! 👋"
  margin = [(width - goodbye.size) // 2, 0].max
  status_y = height // 2
  termisu.set_cursor(margin, status_y)
  termisu.render
  sleep 0.2.seconds

  # Skip intermediate renders rather than accumulating scheduler/render delays.
  goodbye_started = monotonic_now
  goodbye.each_char_with_index do |char, idx|
    termisu.set_cell(margin + idx, status_y, char, fg: Termisu::Color.cyan, attr: Termisu::Attribute::Bold)
    deadline = goodbye_started + ((idx + 1) * 30).milliseconds
    next if monotonic_now >= deadline && idx + 1 < goodbye.size
    termisu.set_cursor(margin + idx + 1, status_y)
    termisu.render
    remaining = deadline - monotonic_now
    sleep remaining if remaining > Time::Span.zero
  end

  # Blink cursor a few times
  3.times do
    termisu.hide_cursor
    termisu.render
    sleep 0.15.seconds
    termisu.set_cursor(margin + goodbye.size, status_y)
    termisu.render
    sleep 0.15.seconds
  end

  termisu.hide_cursor
  termisu.render
  sleep 0.5.seconds
ensure
  termisu.close
end
