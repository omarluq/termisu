# Opt-in image data and passive protocol selection. Neither performs terminal I/O.
#
# ```
# image = Termisu::Graphics::Image.new(2, 1, Bytes[0, 0, 0, 255, 255, 255])
# protocol = Termisu::Graphics::Protocol.resolve # or .resolve(:sixel)
# image.each_text_row(80, 24) { |row| puts row } # " @"
# ```
module Termisu::Graphics
  enum Protocol
    Text
    Kitty
    Sixel

    # Explicit choices bypass detection. Hints can be inherited, so require
    # corroborating evidence and default to text through multiplexers.
    def self.resolve(override : self? = nil, env = ENV) : self
      return override if override
      return Text if env["TMUX"]? || env["STY"]? || env["ZELLIJ"]?

      case env["TERM"]?
      when "xterm-kitty"
        return Kitty if env["KITTY_WINDOW_ID"]?.try(&.to_i?).try(&.positive?)
      when "wezterm", "xterm-256color"
        return Sixel if env["TERM_PROGRAM"]? == "WezTerm" && env["WEZTERM_PANE"]?.try(&.to_i?).try(&.>= 0)
      end
      Text
    end
  end
end

require "./graphics/*"
