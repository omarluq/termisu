enum Termisu::Terminal::Mode
  def raw? : Bool
    self == self.class.raw
  end
end

{% unless flag?(:win32) %}
  # Capturing writes alone doesn't prevent the default backend from opening /dev/tty.
  private class CaptureTTY < Termisu::TTY
    def initialize
      @out = File.open(File::NULL, "r+")
      @infd = @outfd = @out.fd
      @owns_input_fd = false
    end
  end

  private class CaptureBackend < Termisu::Terminal::Backend
    def initialize
      @tty = CaptureTTY.new
      @termios = Termisu::Termios.new(@tty.outfd)
      @infd = @tty.infd
      @outfd = @tty.outfd
    end
  end
{% end %}

# Terminal subclass that captures all writes for verification.
#
# Useful for testing Terminal output including escape sequences
# like BSU/ESU for synchronized updates.
#
# Example:
# ```
# terminal = CaptureTerminal.new(sync_updates: true)
# terminal.set_cell(0, 0, 'X')
# terminal.render
# terminal.output.should contain(Termisu::Terminal::BSU)
# ```
class CaptureTerminal < Termisu::Terminal
  property writes : Array(String) = [] of String
  property captured_flush_count : Int32 = 0
  property size = {80, 24}

  @fake_raw_mode : Bool = false
  @fake_current_mode : Termisu::Terminal::Mode? = nil
  @fake_infd : Int32 = 0
  @fake_outfd : Int32 = 1
  @closed : Bool = false

  def initialize(*, sync_updates : Bool = true, terminfo : Termisu::Terminfo = Termisu::Terminfo.new)
    backend = {% if flag?(:win32) %} nil {% else %} CaptureBackend.new {% end %}
    super(backend: backend, terminfo: terminfo, sync_updates: sync_updates)
  end

  def query_size : {Int32, Int32}
    size
  end

  def write(data : String)
    @writes << data
    # Don't call super - we don't want to write to real TTY
  end

  def write(data : Bytes, columns_advanced = 0)
    @writes << String.new(data)
    # Don't call super - we don't want to write to real TTY
  end

  def flush
    @captured_flush_count += 1
    # Don't call super - we don't want to flush real TTY
  end

  def infd : Int32
    @fake_infd
  end

  def outfd : Int32
    @fake_outfd
  end

  def enable_raw_mode
    @fake_raw_mode = true
    @fake_current_mode = Termisu::Terminal::Mode.raw
  end

  def disable_raw_mode
    @fake_raw_mode = false
    @fake_current_mode = nil
  end

  def raw_mode? : Bool
    @fake_raw_mode
  end

  def with_raw_mode(&)
    previous = @fake_current_mode
    enable_raw_mode
    yield
  ensure
    if previous.nil?
      disable_raw_mode
    else
      self.mode = previous
    end
  end

  def current_mode : Termisu::Terminal::Mode?
    @fake_current_mode
  end

  def mode=(mode : Termisu::Terminal::Mode)
    @fake_current_mode = mode
    @fake_raw_mode = mode.raw?
  end

  # `with_mode` itself is NOT overridden: only this one step is, so every spec that goes
  # through with_mode drives the production ordering — the suspend before the yield, the
  # restore in the ensure. Copying the whole method here instead, which is what this used
  # to do, meant a spec could pin an ordering the shipped code no longer had.
  private def with_backend_mode(mode : Termisu::Terminal::Mode, &)
    previous = @fake_current_mode
    self.mode = mode
    begin
      yield
    ensure
      self.mode = previous || Termisu::Terminal::Mode.raw
    end
  end

  def close
    return if @closed

    @closed = true
    disable_mouse
    disable_focus_tracking
    disable_enhanced_keyboard
    disable_bracketed_paste
    exit_alternate_screen
    disable_raw_mode
    @backend.close
  end

  def closed? : Bool
    @closed
  end

  def output : String
    @writes.join
  end

  def clear_captured
    @writes.clear
    @captured_flush_count = 0
  end
end
