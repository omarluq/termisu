class Termisu::Terminal
  private record Placement, image : Graphics::Image, x : Int32, y : Int32, columns : Int32, rows : Int32,
    protocol : Graphics::Protocol, cell_pixels : Tuple(Int32, Int32)?

  private class Images
    getter slots = Array(Placement?).new(8, nil)
    # Keep old and possibly partially transmitted IDs until a successful flush.
    getter owned = Set(Int32).new
    property? painted = false
    property? transmitting = false

    def put(slot : Int32, placement : Placement?) : Nil
      raise ArgumentError.new("image slot must be in 0..7") unless 0 <= slot < slots.size
      bytes = slots.sum { |entry| entry.try(&.image.rgb.size) || 0 }
      bytes -= slots[slot].try(&.image.rgb.size) || 0
      bytes += placement.try(&.image.rgb.size) || 0
      raise ArgumentError.new("image layer exceeds 12 MiB") if bytes > Graphics::Image::MAX_PIXELS * 3
      slots[slot] = placement
    end
  end

  @images : Images?
  @pending_image_exit = false

  # Place or replace a viewport-fixed overlay at zero-based cells on the next render.
  # Slots 0..7 share 12 MiB of RGB. Reserve Kitty IDs 0x544d0001..0x544d0008
  # exclusively for this Terminal. Higher slots paint last; avoid overlapping protocols.
  # Omit protocol for passive detection. Sixel requires accurate (width, height)
  # cell_pixels, cursor-relative drawing and text overwrite erasure. Update geometry
  # after font changes. Unsafe rasters or bottom-margin placements use ASCII instead.
  # Dirty frames repaint the whole viewport; clear/scroll affect only underlying text.
  def place_image(slot : Int32, image : Graphics::Image, *, x : Int32, y : Int32,
                  columns : Int32, rows : Int32, protocol : Graphics::Protocol? = nil,
                  cell_pixels : Tuple(Int32, Int32)? = nil) : Nil
    dimensions = 1..Graphics::Image::MAX_DIMENSION
    unless x >= 0 && y >= 0 && dimensions.includes?(columns) && dimensions.includes?(rows)
      raise ArgumentError.new("expected nonnegative origin and cell dimensions in 1..4096")
    end
    images = @images || Images.new
    images.put(slot, Placement.new(image, x, y, columns, rows, Graphics::Protocol.resolve(protocol), cell_pixels))
    @images = images
    @established_cursor = nil
  end

  # Remove a retained overlay and reveal the current underlying cells on render.
  def delete_image(slot : Int32) : Nil
    raise ArgumentError.new("image slot must be in 0..7") unless (0..7).includes?(slot)
    return unless images = @images
    images.put(slot, nil)
    @established_cursor = nil
  end

  private def kitty_slot(slot : Int32) : Graphics::Kitty
    Graphics::Kitty.new(0x544d0001_u32 + slot.to_u32, 1_u32)
  end

  private def repaint_images(images : Images, *, hide = false) : Nil
    visible = Set(Int32).new
    render_transaction do
      images.owned.each do |slot|
        send_image(images) { |io| kitty_slot(slot).delete(io) }
      end
      @buffer.sync_to(self, auto_flush: false)
      unless hide
        reset_attributes
        images.slots.each_with_index do |placement, slot|
          next unless placement
          images.painted = true
          draw_image(images, visible, slot, placement)
        end
      end
    end
    images.transmitting = false
    images.owned.clear.concat(visible)
    images.painted = false if hide
    @images = nil if images.slots.all?(Nil)
  rescue error
    invalidate_physical_render_state
    raise error
  end

  private def hide_images : Nil
    return unless images = @images
    return unless images.painted?
    repaint_images(images, hide: true)
    invalidate_buffer
  end

  private def send_image(images : Images, &) : Nil
    io = IO::Memory.new
    yield io
    images.transmitting = true
    write(io.to_slice)
  rescue error
    @pending_image_exit = true
    capture_cleanup_error(error) { recover_output }
    raise error
  end

  # Neither graphics controls nor overlay rows track the physical cursor.
  private def position_image(x : Int32, y : Int32) : Nil
    @cursor.x, @cursor.y = -1, -1
    move_cursor(x, y)
  end

  private def draw_image(images, visible, slot, placement) : Nil
    columns = Math.min(placement.columns, @buffer.width - placement.x)
    rows = Math.min(placement.rows, @buffer.height - placement.y)
    return if columns <= 0 || rows <= 0

    image = placement.image
    position_image(placement.x, placement.y)
    if placement.protocol.kitty?
      images.owned << slot
      visible << slot
      send_image(images) do |io|
        kitty_slot(slot).draw(io, image, columns: columns, rows: rows,
          source_width: (image.width * columns + placement.columns - 1) // placement.columns,
          source_height: (image.height * rows + placement.rows - 1) // placement.rows)
      end
    elsif placement.protocol.sixel? && draw_sixel(images, placement, columns, rows)
      return
    else
      row = 0
      image.each_text_row(placement.columns, placement.rows) do |line|
        position_image(placement.x, placement.y + row) unless row.zero?
        write(line.to_slice[0, Math.min(line.bytesize, columns)])
        row += 1
        break if row == rows
      end
    end
  end

  private def draw_sixel(images, placement, columns, rows) : Bool
    return false unless pixels = placement.cell_pixels
    return false unless query_size == {@buffer.width, @buffer.height}
    cw, ch = pixels
    limit = Graphics::Image::MAX_DIMENSION
    return false unless 0 < cw <= limit // placement.columns && 0 < ch <= limit // placement.rows
    width = cw * placement.columns
    height = ch * placement.rows
    return false if width * height > Graphics::Image::MAX_PIXELS
    # Leave room for the final six-pixel band and cursor advance. Bound worst-case
    # encoded scratch space (64 planes per band plus palette) below 16 MiB.
    bands = (ch * rows + 5) // 6
    return false if bands * 6 >= (@buffer.height - placement.y).to_i64 * ch
    return false if 64 * bands * (cw * columns + 4) + 2048 > 16 * 1024 * 1024
    send_image(images) do |io|
      Graphics::Sixel.write(io, placement.image, width: width, height: height,
        clip: {x: 0, y: 0, width: cw * columns, height: ch * rows})
    end
    true
  end
end
