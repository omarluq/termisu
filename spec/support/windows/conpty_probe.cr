require "../../../src/termisu"

{% if flag?(:win32) %}
  # Standard streams need not be console handles. Sample the attached devices directly.
  def console_mode(name : String) : UInt32
    path = name.to_utf16
    handle = LibC.CreateFileW(path, LibC::GENERIC_READ | LibC::GENERIC_WRITE,
      LibC::FILE_SHARE_READ | LibC::FILE_SHARE_WRITE, nil, LibC::OPEN_EXISTING, 0_u32, nil)
    raise IO::Error.from_winerror("CreateFileW(#{name})") if handle == LibC::INVALID_HANDLE_VALUE

    begin
      raise IO::Error.from_winerror("GetConsoleMode(#{name})") if LibC.GetConsoleMode(handle, out mode) == 0
      mode
    ensure
      raise IO::Error.from_winerror("CloseHandle(#{name})") if LibC.CloseHandle(handle) == 0
    end
  end

  def console_modes : {UInt32, UInt32}
    {console_mode("CONIN$"), console_mode("CONOUT$")}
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

  modes = console_modes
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
  restored = console_modes
  raise "console modes not restored: expected #{modes}, got #{restored}" unless restored == modes
{% else %}
  raise "requires Windows ConPTY"
{% end %}
