module Termisu::Graphics
  # Packed RGB8, top to bottom, with no row padding. At most 12 MiB per image.
  class Image
    MAX_DIMENSION = 4096
    MAX_PIXELS    = 4 * 1024 * 1024

    getter width : Int32
    getter height : Int32
    getter rgb : Bytes

    def initialize(@width : Int32, @height : Int32, rgb : Bytes)
      unless (1..MAX_DIMENSION).includes?(@width) && (1..MAX_DIMENSION).includes?(@height)
        raise ArgumentError.new("image dimensions must be in 1..#{MAX_DIMENSION}")
      end
      pixels = @width * @height
      raise ArgumentError.new("image exceeds #{MAX_PIXELS} pixels") if pixels > MAX_PIXELS
      raise ArgumentError.new("expected #{pixels * 3} RGB bytes") unless rgb.size == pixels * 3
      @rgb = String.new(rgb).to_slice
    end

    # Yield printable ASCII rows sampled to fit the available cells without upscaling.
    def each_text_row(columns : Int32, rows : Int32, & : String ->) : Nil
      return if columns <= 0 || rows <= 0
      columns = Math.min(columns, @width)
      rows = Math.min(rows, @height)
      rows.times do |y|
        start = (y * @height // rows) * @width
        yield String.build(columns) do |line|
          columns.times do |x|
            offset = (start + x * @width // columns) * 3
            brightness = 30 * @rgb[offset] + 59 * @rgb[offset + 1] + 11 * @rgb[offset + 2]
            line << " .:-=+*#%@"[brightness // 2560]
          end
        end
      end
    end
  end
end
