require "../../spec_helper"

describe Termisu::Graphics::Sixel do
  it "scales before clipping and overprints colors without painting the partial band's padding" do
    image = Termisu::Graphics::Image.new(2, 2, Bytes[255, 0, 0, 0, 255, 0, 0, 0, 255, 255, 255, 255])
    io = IO::Memory.new
    Termisu::Graphics::Sixel.write(io, image, width: 5, height: 9, clip: {x: 1, y: 1, width: 4, height: 8})

    # Two columns per quadrant. N sets rows 0..3, o sets 4..5, B sets 0..1.
    io.to_s.should eq("\eP0;1q\"1;1;4;8#3;2;0;0;100#3oo$#12;2;0;100;0#12??NN" \
                      "$#48;2;100;0;0#48NN$#63;2;100;100;100#63??oo-#3BB$#63??BB\e\\")
  end

  it "rounds RGB channels to the nearest level and sets the top bit first" do
    image = Termisu::Graphics::Image.new(1, 2, Bytes[42, 43, 127, 128, 212, 213])
    io = IO::Memory.new
    Termisu::Graphics::Sixel.write(io, image)
    io.to_s.should eq("\eP0;1q\"1;1;1;2#5;2;0;33;33#5@$#43;2;67;67;100#43A\e\\")
  end

  it "downsamples both axes and compresses long runs without a final line advance" do
    image = Termisu::Graphics::Image.new(4096, 12, Bytes.new(4096 * 12 * 3) do |i|
      (i // 3).even? && (i // (4096 * 3)).even? ? 0_u8 : 255_u8
    end)
    io = IO::Memory.new
    Termisu::Graphics::Sixel.write(io, image, width: 2048, height: 6)
    io.to_s.should eq("\eP0;1q\"1;1;2048;6#0;2;0;0;0#0!2048~\e\\")
  end

  it "rejects excessive scaling and invalid clips before writing any bytes" do
    image = Termisu::Graphics::Image.new(1, 1, Bytes[0, 0, 0])
    io = IO::Memory.new
    [{0, 1}, {1, -1}, {4097, 1}, {1, Int32::MAX}, {4096, 1025}].each do |width, height|
      expect_raises(ArgumentError) { Termisu::Graphics::Sixel.write(io, image, width: width, height: height) }
    end
    [{-1, 0, 1, 1}, {0, 1, 1, 1}, {0, 0, 0, 1}, {0, 0, 1, Int32::MIN},
     {Int32::MAX, 0, 2, 1}, {0, 0, 1, Int32::MAX}].each do |x, y, width, height|
      expect_raises(ArgumentError) do
        Termisu::Graphics::Sixel.write(io, image, clip: {x: x, y: y, width: width, height: height})
      end
    end
    io.size.should eq(0)
  end
end
