require "../../src/termisu"

ui = Termisu.new
begin
  image = Termisu::Graphics::Image.new(1, 1, Bytes[255, 0, 0])
  ui.place_image(0, image, x: 2, y: 1, columns: 2, rows: 1, protocol: :kitty)
  ui.place_image(1, image, x: 5, y: 2, columns: 1, rows: 1, protocol: :sixel, cell_pixels: {8, 12})
  ui.render
  ui.render
  ui.with_cooked_mode { puts "HANDOFF" }
  ui.render
ensure
  ui.close
end
puts "CLOSED"
