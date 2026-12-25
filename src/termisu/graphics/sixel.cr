require "./image"

# Writes one DEC Sixel DCS using 64 RGB registers (four levels per channel).
# See https://vt100.net/docs/vt3xx-gp/chapter14.html
# The caller owns placement, scrolling mode, repaint and recovery from I/O errors.
module Termisu::Graphics::Sixel
  alias Clip = NamedTuple(x: Int32, y: Int32, width: Int32, height: Int32)

  # Scale by nearest neighbor to *width* × *height* pixels (same limits as Image),
  # then encode only *clip*, a nonempty rectangle in that scaled pixel grid.
  # No cursor movements, deletion commands or flushes are added.
  #
  # ```
  # Termisu::Graphics::Sixel.write(io, image, width: 320, height: 180,
  #   clip: {x: 10, y: 0, width: 310, height: 180})
  # ```
  def self.write(io : IO, image : Image, *, width : Int32 = image.width, height : Int32 = image.height,
                 clip : Clip = {x: 0, y: 0, width: width, height: height}) : Nil
    validate(width, height, clip)
    columns = clip[:width]
    rows = clip[:height]
    # At most 256 KiB of plane storage. RLE never expands a plane, so even 64 planes
    # per band cost at most 64 * ceil(rows / 6) * (columns + 4) bytes plus header/palette.
    planes = Bytes.new(columns * 64)
    defined = 0_u64
    io << "\eP0;1q\"1;1;" << columns << ';' << rows
    0.step(to: rows - 1, by: 6) do |y|
      io << '-' if y > 0
      planes.fill(0_u8)
      lengths = StaticArray(Int32, 64).new(0)
      Math.min(6, rows - y).times do |bit|
        source_y = (clip[:y] + y + bit) * image.height // height
        columns.times do |x|
          source_x = (clip[:x] + x) * image.width // width
          color = register(image.rgb, (source_y * image.width + source_x) * 3)
          planes[color * columns + x] |= 1_u8 << bit
          lengths[color] = Math.max(lengths[color], x + 1)
        end
      end
      defined = write_band(io, planes, columns, lengths, defined)
    end
    io << "\e\\"
  end

  private def self.validate(width : Int32, height : Int32, clip : Clip) : Nil
    dimensions = 1..Image::MAX_DIMENSION
    unless dimensions.includes?(width) && dimensions.includes?(height) && width * height <= Image::MAX_PIXELS
      raise ArgumentError.new("invalid Sixel raster dimensions")
    end
    unless clip[:width] > 0 && clip[:height] > 0 &&
           (0..width - clip[:width]).includes?(clip[:x]) && (0..height - clip[:height]).includes?(clip[:y])
      raise ArgumentError.new("Sixel clip must be inside the scaled raster")
    end
  end

  private def self.register(rgb : Bytes, offset : Int32) : Int32
    red = (rgb[offset].to_i + 42) // 85
    green = (rgb[offset + 1].to_i + 42) // 85
    blue = (rgb[offset + 2].to_i + 42) // 85
    red * 16 + green * 4 + blue
  end

  private def self.write_band(io : IO, planes : Bytes, columns : Int32, lengths : StaticArray(Int32, 64),
                              defined : UInt64) : UInt64
    first = true
    lengths.each_with_index do |length, color|
      next if length == 0
      io << '$' unless first
      first = false
      mask = 1_u64 << color
      if (defined & mask) == 0
        io << '#' << color << ";2"
        {16, 4, 1}.each { |factor| io << ';' << (color // factor % 4 * 100 + 1) // 3 }
        defined |= mask
      end
      io << '#' << color
      write_plane(io, planes[color * columns, length])
    end
    defined
  end

  private def self.write_plane(io : IO, plane : Bytes) : Nil
    start = 0
    while start < plane.size
      value = plane[start]
      stop = start + 1
      while stop < plane.size && plane[stop] == value
        stop += 1
      end
      count = stop - start
      if count >= 4
        io << '!' << count
        count = 1
      end
      count.times { io.write_byte(value + 63_u8) }
      start = stop
    end
  end
end
