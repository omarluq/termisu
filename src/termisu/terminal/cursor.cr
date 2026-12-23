class Termisu::Terminal
  struct Cursor
    property x : Int32 = 0
    property y : Int32 = 0
    property? visible : Bool
    property? blink : Bool = false
    property shape : Shape = Shape::Block

    def initialize(@visible = false)
    end

    enum Shape
      Block     = 1
      Underline = 3
      Bar       = 5
    end
  end

  private def apply_cursor_state
    desired = @cursor
    begin
      x, y = desired.x, desired.y
      width, height = size
      if width > 0 && height > 0
        @cursor.x, @cursor.y = -1, -1
        move_cursor(x, y)
      else
        # There is no physical position to establish yet. Keep the logical
        # request intact so a later resize can apply it.
        @cursor.x, @cursor.y = x, y
      end

      if desired.visible?
        @cursor.visible = false
        show_cursor
      else
        @cursor.visible = true
        hide_cursor
      end
    rescue error
      # Preserve the requested cursor state if any of the forced emissions
      # fails. Rendering will force the complete state again on its next try.
      @cursor = desired
      raise error
    end
  end

  def hide_cursor
    return unless @cursor.visible?
    write(@terminfo.hide_cursor_seq)
    @cursor.visible = false
  rescue error
    invalidate_physical_render_state
    raise error
  end

  def show_cursor
    return if @cursor.visible?
    write(@terminfo.show_cursor_seq)
    @cursor.visible = true
    write_cursor
  rescue error
    invalidate_physical_render_state
    raise error
  end

  def enable_cursor_blink
    return if @cursor.blink?
    @cursor.blink = true
    write_cursor
  rescue error
    invalidate_physical_render_state
    raise error
  end

  def disable_cursor_blink
    return unless @cursor.blink?
    @cursor.blink = false
    write_cursor
  rescue error
    invalidate_physical_render_state
    raise error
  end

  def cursor_shape=(shape : Cursor::Shape)
    return shape if @cursor.shape == shape
    @cursor.shape = shape
    write_cursor
    shape
  rescue error
    invalidate_physical_render_state
    raise error
  end

  private def write_cursor
    return unless @cursor.visible?

    # DECSCUSR controls shape and blink. cvvis can change visibility or shape instead.
    write("\e[#{@cursor.shape.value + (@cursor.blink? ? 0 : 1)} q")
  end

  def move_cursor(
    x : Int32 = @cursor.x,
    y : Int32 = @cursor.y,
  )
    width, height = size
    if width <= 0 || height <= 0
      if x != @cursor.x || y != @cursor.y
        @cursor.x, @cursor.y = x, y
        @established_cursor = nil
      end
      return
    end

    x = x.clamp(0, width - 1)
    y = y.clamp(0, height - 1)

    return if x == @cursor.x && y == @cursor.y

    if @terminfo.cup_is_standard?
      write_cup_direct(x, y)
    else
      seq = @terminfo.cursor_position_seq(y, x)
      if seq.empty?
        write("\e[#{y + 1};#{x + 1}H")
      else
        write(seq)
      end
    end

    @cursor.x, @cursor.y = x, y
  rescue error
    invalidate_physical_render_state
    raise error
  end

  # Streams the standard CSI cursor-position sequence through the scratch
  # buffer (byte-identical to cursor_position_seq output) so per-move String
  # allocation is avoided on the rendering hot path.
  private def write_cup_direct(x : Int32, y : Int32) : Nil
    buf = @seq_buffer
    buf.clear
    buf << "\e["
    append_decimal(buf, y + 1)
    buf.write_byte 0x3B_u8 # ';'
    append_decimal(buf, x + 1)
    buf.write_byte 0x48_u8 # 'H'
    write(buf.to_slice)
  end

  # Coordinates are 1-based and clamped to the terminal size, so values
  # beyond the DECIMAL table only occur on very large terminals.
  private def append_decimal(buf : IO::Memory, value : Int32) : Nil
    if 0 <= value < 256
      buf << DECIMAL[value]
    else
      value.to_s(buf)
    end
  end

  private def with_ephemeral_cursor(visible : Bool = false, &)
    cursor_backup = @cursor
    primary_error : Exception? = nil
    @cursor = Cursor.new visible

    begin
      apply_cursor_state
      yield
    rescue error
      primary_error = error
    ensure
      @cursor = cursor_backup
      primary_error = capture_cleanup_error(primary_error) { apply_cursor_state }
    end

    raise primary_error if primary_error
  end

  # Write *data* to the terminal. Use *columns_advanced* to specify how
  # much this will move the cursor to the right. If this would move the
  # cursor beyond the terminal's width, it will wrap into the next line
  def write(data : String, columns_advanced = 0)
    recover_output
    @backend.write(data)
    advance_cursor(columns_advanced)
    @established_cursor = nil
  rescue error
    invalidate_physical_render_state
    raise error
  end

  # Byte overload of `write` for pre-composed escape sequences and batch
  # content; streams to the backend without materializing a String.
  def write(data : Bytes, columns_advanced = 0)
    recover_output
    @backend.write(data)
    advance_cursor(columns_advanced)
    @established_cursor = nil
  rescue error
    invalidate_physical_render_state
    raise error
  end

  private def advance_cursor(columns_advanced : Int32) : Nil
    return if columns_advanced == 0

    width, _height = size
    return if width <= 0

    x = @cursor.x + columns_advanced

    # Reaching the row's last column hands the next position to the TERMINAL, whose
    # wrap behaviour is `am` (auto_right_margin) plus `xenl` (eat_newline_glitch) --
    # two terminfo booleans we neither assert with DECAWM nor read. Deriving the
    # landing spot from OUR width instead assumed the terminal counts columns exactly
    # as we do, and `move_cursor` then skipped the CUP because its tracked position
    # already "matched". One grapheme the terminal measures differently (an emoji the
    # width table calls narrow, say) therefore displaced every row below it, with no
    # absolute positioning left anywhere in the frame to re-anchor them.
    #
    # Dropping the tracked position instead (the same -1 sentinel `apply_cursor_state`
    # uses for "unknown") costs one CUP per row that runs to the edge -- for a 200x50
    # sync, 50 sequences of ~7 bytes against a 10 000-cell frame -- and confines any
    # such disagreement to the single row it happens on.
    if x >= width
      @cursor.x, @cursor.y = -1, -1
      return
    end

    @cursor.x = x
  end
end
