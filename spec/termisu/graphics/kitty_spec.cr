require "../../spec_helper"

private class KittyOutput < IO::Memory
  getter flushes = 0

  def flush : Nil
    @flushes += 1
  end
end

describe Termisu::Graphics::Kitty do
  slot = Termisu::Graphics::Kitty.new(42_u32, 7_u32)
  pixel = Termisu::Graphics::Image.new(1, 1, Bytes[255, 0, 0])

  it "scales a top-left crop at the cursor without advancing or requesting replies" do
    io = IO::Memory.new
    image = Termisu::Graphics::Image.new(2, 2, Bytes.new(12, &.to_u8))
    slot.draw(io, image, columns: 8, rows: 3, source_width: 1, source_height: 1)
    io.to_s.should eq("\e_Ga=T,t=d,f=24,i=42,p=7,s=2,v=2,w=1,h=1,c=8,r=3,C=1,q=2,m=0;AAECAwQFBgcICQoL\e\\")
  end

  it "reassembles strict RGB across exact and partial 4096-byte chunk boundaries" do
    [1, 1023, 1024, 1025, 2048, 2049].each do |width|
      rgb = Bytes.new(width * 3, &.to_u8!)
      image = Termisu::Graphics::Image.new(width, 1, rgb)
      io = KittyOutput.new
      slot.draw(io, image, columns: 1, rows: 2)
      io.flushes.should eq(0)
      chunks = io.to_s.split("\e\\")
      chunks.pop.should eq("")
      chunks.size.should eq((width + 1023) // 1024)
      payload = IO::Memory.new
      chunks.each_with_index do |chunk, index|
        header, data = chunk.split(';', 2)
        prefix = index.zero? ? "\e_Ga=T,t=d,f=24,i=42,p=7,s=#{width},v=1,w=#{width},h=1,c=1,r=2,C=1," : "\e_G"
        more = index < chunks.size - 1
        header.should eq("#{prefix}q=2,m=#{more ? 1 : 0}")
        data.bytesize.should eq(more ? 4096 : width * 4 - index * 4096)
        payload << data
      end
      Base64.decode(payload.to_s).should eq(rgb)
    end
  end

  it "targets only the owned pair for deletion and resource release" do
    io = IO::Memory.new
    slot.delete(io)
    Termisu::Graphics::Kitty.new(UInt32::MAX, 8_u32).delete(io)
    io.to_s.should eq("\e_Gq=2,d=I,i=42,p=7,a=d\e\\\e_Gq=2,d=I,i=4294967295,p=8,a=d\e\\")
  end

  it "rejects anonymous IDs" do
    expect_raises(ArgumentError) { Termisu::Graphics::Kitty.new(0_u32, 1_u32) }
    expect_raises(ArgumentError) { Termisu::Graphics::Kitty.new(1_u32, 0_u32) }
  end

  it "validates cell and source bounds before emitting anything" do
    io = IO::Memory.new
    [-1, 0, Termisu::Graphics::Image::MAX_DIMENSION + 1, Int32::MAX].each do |bad|
      expect_raises(ArgumentError) { slot.draw(io, pixel, columns: bad, rows: 1) }
      expect_raises(ArgumentError) { slot.draw(io, pixel, columns: 1, rows: bad) }
    end
    [-1, 0, 2].each do |bad|
      expect_raises(ArgumentError) { slot.draw(io, pixel, columns: 1, rows: 1, source_width: bad) }
      expect_raises(ArgumentError) { slot.draw(io, pixel, columns: 1, rows: 1, source_height: bad) }
    end
    io.size.should eq(0)
  end
end
