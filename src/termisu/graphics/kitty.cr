require "base64"

module Termisu::Graphics
  # One direct RGB placement. Reserve a unique image ID for its lifetime:
  # retransmitting an image ID replaces its data and all its placements.
  # Position the cursor first and serialize writes through the final chunk.
  # Requires Kitty's C=1 policy (0.20+); no queries, replies or flushes.
  #
  # ```
  # slot = Termisu::Graphics::Kitty.new(image_id: 42_u32, placement_id: 1_u32)
  # slot.draw(io, image, columns: 10, rows: 5)
  # slot.delete(io)
  # ```
  #
  # See https://sw.kovidgoyal.net/kitty/graphics-protocol/
  struct Kitty
    private CHUNK_BYTES = 4096 // 4 * 3

    def initialize(@image_id : UInt32, @placement_id : UInt32)
      raise ArgumentError.new("Kitty IDs must be nonzero") if @image_id.zero? || @placement_id.zero?
    end

    # Scale the top-left source rectangle (pixels) to the visible cells.
    # For right/bottom clipping reduce both source and destination extents.
    def draw(io : IO, image : Image, *, columns : Int32, rows : Int32,
             source_width : Int32 = image.width, source_height : Int32 = image.height) : Nil
      unless (1..Image::MAX_DIMENSION).includes?(columns) && (1..Image::MAX_DIMENSION).includes?(rows)
        raise ArgumentError.new("Kitty cell dimensions must be in 1..#{Image::MAX_DIMENSION}")
      end
      unless (1..image.width).includes?(source_width) && (1..image.height).includes?(source_height)
        raise ArgumentError.new("Kitty source rectangle must fit the image")
      end

      io << "\e_Ga=T,t=d,f=24,i=" << @image_id << ",p=" << @placement_id
      io << ",s=" << image.width << ",v=" << image.height << ",w=" << source_width << ",h=" << source_height
      io << ",c=" << columns << ",r=" << rows << ",C=1,"
      rgb = image.rgb
      until rgb.empty?
        size = Math.min(CHUNK_BYTES, rgb.size)
        io << (size < rgb.size ? "q=2,m=1;" : "q=2,m=0;")
        # The IO overload flushes before the chunk terminator.
        io << Base64.strict_encode(rgb[0, size])
        io << "\e\\"
        rgb = rgb[size..]
        io << "\e_G" unless rgb.empty?
      end
    end

    # Remove only this placement and free its image data if unreferenced.
    def delete(io : IO) : Nil
      # A recovery ST must never complete a truncated a=d (delete all visible images).
      io << "\e_Gq=2,d=I,i=" << @image_id << ",p=" << @placement_id << ",a=d\e\\"
    end
  end
end
