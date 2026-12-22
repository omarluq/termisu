require "../../../src/termisu"

{% if flag?(:win32) %}
  def console_mode(handle : LibC::HANDLE) : UInt32
    raise "GetConsoleMode failed" if LibC.GetConsoleMode(handle, out mode) == 0
    mode
  end

  def frame(term : Termisu, text : String, x : Int32, y : Int32) : Nil
    text.each_char_with_index do |char, index|
      raise "cell outside buffer" unless term.set_cell(x + index, y, char)
    end
    term.render
  end

  def expect_key(term : Termisu, char : Char) : Nil
    event = term.poll_event(5.seconds)
    raise "expected #{char}, got #{event.inspect}" unless event.as?(Termisu::Event::Key).try(&.char) == char
  end

  input = LibC.GetStdHandle(LibC::STD_INPUT_HANDLE)
  output = LibC.GetStdHandle(LibC::STD_OUTPUT_HANDLE)
  modes = {console_mode(input), console_mode(output)}
  term = Termisu.new
  begin
    raise "unexpected startup size #{term.size}" unless term.size == {80, 24}
    frame(term, "READY", 0, 0)
    expect_key(term, 'k')
    frame(term, "INPUT", 0, 1)
    event = term.poll_event(5.seconds)
    unless event.is_a?(Termisu::Event::Resize) && {event.width, event.height} == {100, 30} && term.size == {100, 30}
      raise "expected 100x30 resize, got #{event.inspect} and size #{term.size}"
    end
    frame(term, "RESIZED", 90, 28)
    expect_key(term, 'q')
  ensure
    term.close
  end
  raise "console modes not restored" unless {console_mode(input), console_mode(output)} == modes
{% else %}
  raise "requires Windows ConPTY"
{% end %}
