module Termisu::Testing
  # High-level E2E harness: spawns a program on a PTY, continuously emulates its
  # output into a `Screen`, and exposes assertion helpers that mirror JS terminal
  # test runners (`get_by_text`, `get_cursor`, snapshot) — with auto-retrying
  # waits so tests don't sprinkle fixed `sleep`s.
  #
  # Prefer the block form which guarantees cleanup:
  #
  # ```
  # Termisu::Testing.terminal("./bin/app", cols: 100, rows: 50) do |t|
  #   t.get_by_text("Ready").should be_true
  #   t.write("q")
  # end
  # ```
  class Terminal
    # Byte sequences for common special keys (xterm/standard).
    KEYS = {
      up: "\e[A", down: "\e[B", right: "\e[C", left: "\e[D",
      enter: "\r", esc: "\e", tab: "\t", backspace: "\u{7f}", space: " ",
      home: "\e[H", end: "\e[F", page_up: "\e[5~", page_down: "\e[6~",
    }

    getter screen : Screen
    getter cols : Int32
    getter rows : Int32

    @pty : Pty
    # Shared with the reader fiber (start_reader); access is synchronized.
    @started = Atomic(Bool).new(false)
    @reader_finished = Atomic(Bool).new(false)
    @state_lock = Mutex.new
    @last_activity : MonotonicTime
    @reader_error : Exception? = nil

    def initialize(
      program : String,
      args : Array(String) = [] of String,
      *,
      @cols : Int32 = 100,
      @rows : Int32 = 50,
      env : Hash(String, String)? = nil,
    )
      @screen = Screen.new(@cols, @rows)
      @pty = Pty.new(program, args, cols: @cols, rows: @rows, env: env)
      @last_activity = monotonic_now
      start_reader
    end

    # Spawns *program*, yields the harness, and always cleans up.
    def self.terminal(
      program : String,
      args : Array(String) = [] of String,
      *,
      cols : Int32 = 100,
      rows : Int32 = 50,
      env : Hash(String, String)? = nil,
      &
    )
      merged = {"TERM" => "xterm-256color"}
      env.try { |e| merged.merge!(e) }
      term = new(program, args, cols: cols, rows: rows, env: merged)
      begin
        yield term
      ensure
        term.close
      end
    end

    # --- input ---

    # Sends raw text to the program.
    def write(data : String) : Nil
      @pty.write(data)
    end

    # Sends a single character.
    def key_press(char : Char) : Nil
      write(char.to_s)
    end

    # Sends a named special key (see `KEYS`).
    def key(name : Symbol) : Nil
      seq = KEYS[name]? || raise ArgumentError.new("unknown key #{name.inspect}")
      write(seq)
    end

    # Resizes the terminal (delivers SIGWINCH to the child).
    def resize(cols : Int32, rows : Int32) : Nil
      raise ArgumentError.new("cols and rows must be positive") if cols <= 0 || rows <= 0

      @state_lock.synchronize do
        @pty.resize(cols, rows)
        @screen.resize(cols, rows)
        @cols = cols
        @rows = rows
      end
    end

    # --- assertions / readout ---

    # Waits (up to *timeout*) until *pattern* appears on screen. Returns whether
    # it became visible — assert with `.should be_true`.
    def get_by_text(pattern : String | Regex, timeout : Time::Span = 3.seconds) : Bool
      wait_until(timeout) { @state_lock.synchronize { @screen.includes?(pattern) } }
    end

    # Cursor position once the screen settles.
    def cursor : {Int32, Int32}
      wait_stable
      @state_lock.synchronize { {@screen.cursor_x, @screen.cursor_y} }
    end

    # Waits for *pattern* to appear, then returns its first {x, y} (or nil).
    def locate(pattern : String | Regex, timeout : Time::Span = 3.seconds) : {Int32, Int32}?
      get_by_text(pattern, timeout)
      @state_lock.synchronize { @screen.locate(pattern) }
    end

    # Current {x, y} of *pattern* right now, without waiting (returns nil if
    # absent). Use for polling a moving element; use `locate` to wait for it to
    # appear. Reads `@screen` under the same lock the reader fiber writes with.
    def find(pattern : String | Regex) : {Int32, Int32}?
      @state_lock.synchronize { @screen.locate(pattern) }
    end

    # The text of screen row *y* once the screen settles.
    def row(y : Int32) : String
      wait_stable
      @state_lock.synchronize { @screen.row_text(y) }
    end

    # Sends a Ctrl+<char> combination (e.g. `ctrl('c')` → 0x03).
    def ctrl(char : Char) : Nil
      write(((char.downcase.ord) & 0x1f).chr.to_s)
    end

    # Whether the cursor is currently visible (waits for the screen to settle).
    def cursor_visible? : Bool
      wait_stable
      @state_lock.synchronize { @screen.cursor_visible? }
    end

    # Styled snapshot of the rendered screen (glyph grid + per-cell fg/bg/attr).
    # *mask* blanks volatile regions (matched per row) so animated screens are
    # deterministic.
    def snapshot(mask : Array(Regex) = [] of Regex) : String
      wait_stable
      @state_lock.synchronize { @screen.to_styled_s(mask) }
    end

    # Blocks until *block* returns true, or *timeout* elapses. Yields to the
    # reader fiber between checks (no busy spin).
    def wait_until(timeout : Time::Span = 3.seconds, &) : Bool
      deadline = monotonic_now + timeout
      loop do
        return true if yield
        return false if monotonic_now >= deadline
        sleep 1.millisecond
      end
    end

    # Blocks until the program has produced no new output for *quiet_for*
    # (render-stable), or *timeout* elapses. Returns whether the screen actually
    # stabilized: animated screens (a spinner, a moving element) never quiesce
    # and return `false` on timeout by design — callers mask the volatile region
    # rather than rely on stability.
    def wait_stable(quiet_for : Time::Span = 80.milliseconds, timeout : Time::Span = 3.seconds) : Bool
      deadline = monotonic_now + timeout
      loop do
        last = @state_lock.synchronize { @last_activity }
        return true if @started.get && (monotonic_now - last) >= quiet_for
        return false if monotonic_now >= deadline
        sleep 5.milliseconds
      end
    end

    # Whether the program has exited.
    def exited? : Bool
      @pty.exited?
    end

    # Returns nil on timeout. Output can still be draining after process exit.
    def wait_for_exit(timeout : Time::Span = 3.seconds) : Process::Status?
      @pty.wait_for_exit(timeout)
    end

    # EOF or a reader failure can precede process exit.
    def reader_finished? : Bool
      @reader_finished.get
    end

    # Captures failure-time state without waiting for output or child shutdown.
    def diagnostics : String
      terminated = @pty.process.terminated?
      @state_lock.synchronize do
        String.build do |io|
          io << "child_pid=#{@pty.process.pid} child_terminated=#{terminated}\n"
          io << "reader_finished=#{@reader_finished.get} reader_error="
          io << (@reader_error.try(&.inspect_with_backtrace) || "none") << '\n'
          io << "output_idle_ms=#{(monotonic_now - @last_activity).total_milliseconds.round(1)}\n"
          io << "Screen:\n" << @screen
        end
      end
    end

    # Stops the program and releases the PTY. Idempotent.
    def close : Nil
      @pty.close
    end

    private def start_reader : Nil
      spawn do
        buf = Bytes.new(8192)
        loop do
          n = begin
            @pty.master.read(buf)
          rescue error : IO::Error
            {% if flag?(:linux) %}
              raise error unless error.os_error == Errno::EIO
              0 # Linux reports PTY slave hangup as EIO instead of EOF.
            {% else %}
              raise error
            {% end %}
          end
          break if n == 0 # EOF
          # Mutate @screen under the same lock the reader-facing helpers read
          # with, so a multi-threaded runtime never observes a half-applied
          # grid. feed() is pure CPU (no yield), so the lock is held briefly.
          @state_lock.synchronize do
            @screen.feed(buf[0, n])
            @last_activity = monotonic_now
          end
          @started.set(true)
        end
      rescue error
        @state_lock.synchronize { @reader_error = error }
      ensure
        @reader_finished.set(true)
      end
    end
  end

  # Convenience module-level entry: `Termisu::Testing.terminal(...) { |t| ... }`.
  def self.terminal(
    program : String,
    args : Array(String) = [] of String,
    *,
    cols : Int32 = 100,
    rows : Int32 = 50,
    env : Hash(String, String)? = nil,
    &
  )
    Terminal.terminal(program, args, cols: cols, rows: rows, env: env) do |term|
      yield term
    end
  end
end
