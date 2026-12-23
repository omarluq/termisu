# Output color ceiling. Auto is resolved once when assigned, not per frame.
enum Termisu::ColorDepth
  Auto
  ANSI8
  ANSI256
  RGB

  # Passive hints only. An inherited COLORTERM may describe the outer terminal.
  def self.detect(term : String? = ENV["TERM"]?, colorterm : String? = ENV["COLORTERM"]?) : self
    name = term.try(&.downcase) || {{ flag?(:win32) ? "xterm-256color" : "" }}
    return ANSI8 if name.empty? || name == "dumb" || name == "linux" || name.starts_with?("linux-")
    return RGB if {"-direct", "-truecolor", "-24bit"}.any? { |suffix| name.ends_with?(suffix) }
    unless name.starts_with?("tmux") || name.starts_with?("screen")
      return RGB if {"truecolor", "24bit"}.includes?(colorterm.try(&.downcase))
    end
    name.includes?("256color") ? ANSI256 : ANSI8
  end
end
