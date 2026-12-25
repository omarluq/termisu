# Main Termisu class - Terminal User Interface library.
#
# Provides a clean, minimal API for terminal manipulation by delegating
# all logic to specialized components: Terminal and Reader.
#
# The async event system uses Event::Loop to multiplex multiple event sources:
# - Input events (keyboard, mouse)
# - Resize events (terminal size changes)
# - Timer events (optional, for animation/game loops)
#
# Example:
# ```
# termisu = Termisu.new
#
# # Set cells with colors and attributes
# termisu.set_cell(10, 5, 'H', fg: Color.red, bg: Color.black, attr: Attribute::Bold)
# termisu.set_cell(11, 5, 'i', fg: Color.green)
# termisu.set_cell(12, 5, '!', fg: Color.blue)
#
# # Render applies changes (diff-based rendering)
# termisu.render
#
# termisu.close
# ```
class Termisu
  @ownership : TerminalOwnership
  @closed : Atomic(Bool)
  @terminal : Terminal
  @reader : Reader
  @input_parser : Input::Parser
  @input_source : Event::Source::Input
  @resize_source : Event::Source::Resize
  @event_loop : Event::Loop
  @timer_source : Event::Source::Timer | Event::Source::SystemTimer | Nil
  @mode_scope_gate : ModeScopeGate
  @input_ownership_lock : Mutex
  @raw_input_owner : Fiber?
  @raw_input_depth : Int32
  @input_pause_depth : Int32

  # Initializes Termisu with all required components.
  #
  # Sets up terminal I/O, rendering, input reader, and async event system.
  # Automatically enables raw mode and enters alternate screen.
  #
  # The Event::Loop is started with Input and Resize sources by default.
  # Timer source is optional and can be enabled with `enable_timer`.
  # Raises `TerminalInUseError` if another live Termisu instance already owns
  # the process's controlling terminal.
  #
  # Parameters:
  # - `sync_updates` - Enable DEC mode 2026 synchronized updates (default: true).
  #   When enabled, render operations are wrapped in BSU/ESU sequences to
  #   prevent screen tearing. Unsupported terminals ignore these sequences.
  def initialize(*, sync_updates : Bool = true)
    @ownership = TerminalOwnership.acquire
    @closed = Atomic(Bool).new(false)
    @mode_scope_gate = ModeScopeGate.new
    @input_ownership_lock = Mutex.new
    @raw_input_owner = nil
    @raw_input_depth = 0
    @input_pause_depth = 0

    resources = begin
      initialize_resources(sync_updates)
    rescue ex
      @ownership.release
      raise ex
    end

    @terminal = resources[:terminal]
    @reader = resources[:reader]
    @input_parser = resources[:input_parser]
    @input_source = resources[:input_source]
    @resize_source = resources[:resize_source]
    @event_loop = resources[:event_loop]
    @timer_source = nil.as((Event::Source::Timer | Event::Source::SystemTimer)?)
  end

  # Builds all terminal resources transactionally. Keeping partially-created
  # values local lets a failed constructor unwind them before the ownership
  # lease is released by initialize.
  private def initialize_resources(sync_updates : Bool) : NamedTuple(
    terminal: Terminal,
    reader: Reader,
    input_parser: Input::Parser,
    input_source: Event::Source::Input,
    resize_source: Event::Source::Resize,
    event_loop: Event::Loop,
  )
    terminal = nil.as(Terminal?)
    reader = nil.as(Reader?)
    input_parser = nil.as(Input::Parser?)
    input_source = nil.as(Event::Source::Input?)
    resize_source = nil.as(Event::Source::Resize?)
    event_loop = nil.as(Event::Loop?)

    begin
      Logging.setup
      lifecycle_log { Log.info { "Initializing Termisu v#{VERSION}" } }

      terminal = build_terminal(sync_updates)
      reader = {% if flag?(:win32) %}
                 Reader.new(terminal.infd, output_fd: terminal.outfd)
               {% else %}
                 Reader.new(terminal.infd)
               {% end %}
      input_parser = Input::Parser.new(reader)
      input_parser.focus_tracking_enabled = ->terminal.focus_tracking?

      lifecycle_log { Log.debug { "Terminal size: #{terminal.size}" } }

      # Create async event sources before acquiring terminal modes.
      input_source = Event::Source::Input.new(reader, input_parser)
      # Must be query_size (live ioctl), not size (cached) - the resize
      # source detects changes by re-querying the terminal dimensions.
      resize_terminal = terminal
      resize_source = Event::Source::Resize.new(-> { resize_terminal.query_size })

      event_loop = build_event_loop
      event_loop.add_source(input_source)
      event_loop.add_source(resize_source)

      terminal.enable_raw_mode
      event_loop.start

      lifecycle_log { Log.debug { "Event loop started with sources: #{event_loop.source_names}" } }

      terminal.enter_alternate_screen
      lifecycle_log { Log.debug { "Raw mode enabled, alternate screen entered" } }
    rescue error
      event_loop.try(&.stop) rescue nil
      reader.try(&.close) rescue nil
      terminal.try(&.close) rescue nil
      Logging.flush rescue nil
      Logging.close
      raise error
    end

    if terminal && reader && input_parser && input_source && resize_source && event_loop
      {
        terminal:      terminal,
        reader:        reader,
        input_parser:  input_parser,
        input_source:  input_source,
        resize_source: resize_source,
        event_loop:    event_loop,
      }
    else
      raise Termisu::Error.new("Termisu initialization completed without all components")
    end
  end

  protected def build_terminal(sync_updates : Bool) : Terminal
    # Resolve terminfo before opening the TTY so failure cannot leak a backend.
    terminfo = Terminfo.new
    Terminal.new(terminfo: terminfo, sync_updates: sync_updates)
  end

  protected def build_event_loop : Event::Loop
    Event::Loop.new
  end

  # Closes Termisu and cleans up all resources.
  #
  # Performs graceful shutdown in the correct order:
  # 1. Stop event loop (stops all sources, closes channel, waits for fibers)
  # 2. Exit alternate screen
  # 3. Disable raw mode
  # 4. Close reader and terminal
  #
  # The event loop is stopped first to ensure fibers that might be using
  # the reader are terminated before the reader is closed.
  def close
    if @mode_scope_gate.owned_by_current_fiber?
      raise Termisu::Error.new("cannot close Termisu from inside its terminal mode scope")
    end

    # Mark closing while holding the input lock so an in-flight raw lease
    # release either finishes its restart first or observes the closed state.
    won_close = @input_ownership_lock.synchronize do
      @closed.compare_and_set(false, true)[1]
    end
    return unless won_close

    # Use the mode gate only as a barrier. Once the active scope restores, the
    # closed flag rejects every queued/new scope, so teardown must not retain
    # the gate while synchronously stopping and joining event-source fibers.
    @mode_scope_gate.synchronize { }

    lifecycle_log { Log.info { "Closing Termisu" } }

    # Keep ownership until every process-global and terminal resource has been
    # shut down. Preserve the first failure while still running every cleanup
    # step and releasing the ownership lease.
    error = capture_cleanup_error(nil) do
      @event_loop.stop
      lifecycle_log { Log.debug { "Event loop stopped" } }
    end
    error = capture_cleanup_error(error) { @reader.close }
    error = capture_cleanup_error(error) { @terminal.close }
    error = capture_cleanup_error(error) { Logging.flush }
    error = capture_cleanup_error(error) { Logging.close }
    error = capture_cleanup_error(error) { @ownership.release }
    raise error if error
  end

  private def capture_cleanup_error(error : Exception?, &) : Exception?
    yield
    error
  rescue ex
    error || ex
  end

  private def lifecycle_log(&) : Nil
    yield
  rescue
    # Logging must never change lifecycle state or prevent cleanup.
  end

  # --- Terminal Operations ---

  # Returns terminal size as {width, height}.
  delegate size, to: @terminal

  # Returns true if alternate screen mode is active.
  delegate alternate_screen?, to: @terminal

  # Returns true if raw mode is enabled.
  delegate raw_mode?, to: @terminal

  # Returns true if synchronized updates (DEC mode 2026) are enabled.
  #
  # When enabled, render operations are wrapped in BSU/ESU sequences
  # to prevent screen tearing. Enabled by default.
  delegate sync_updates?, to: @terminal

  # Enable SGR 4:n and 58/59 on compatible terminals.
  delegate extended_underlines?, to: @terminal

  def extended_underlines=(enabled : Bool) : Nil
    @terminal.extended_underlines = enabled
  end

  # Resolved output ceiling. Assign :auto to detect it from TERM and COLORTERM.
  delegate color_depth, to: @terminal

  def color_depth=(depth : ColorDepth) : Nil
    @terminal.color_depth = depth
  end

  # Sets whether synchronized updates are enabled.
  #
  # Can be toggled at runtime. Set to false for debugging or
  # compatibility with terminals that misbehave with sync sequences.
  def sync_updates=(value : Bool)
    @terminal.sync_updates = value
  end

  # --- Cell Buffer Operations ---

  # Sets a cell at the specified position.
  #
  # Parameters:
  # - x: Column position (0-based)
  # - y: Row position (0-based)
  # - grapheme or ch: One grapheme cluster (`String`) or one code point (`Char`),
  #   passed positionally or by name
  # - fg: Foreground color (default: white)
  # - bg: Background color (default: default terminal color)
  # - attr: Text attributes (default: None)
  # - underline_style: Underline variant, e.g. `:curly` (implies Underline)
  # - underline_color: Independent color (defaults to following the foreground)
  # - link: Optional `Hyperlink`; omitting it clears the previous link.
  #
  # Returns false if the input is invalid for display or does not fit at (x, y).
  #
  # Example:
  # ```
  # termisu.set_cell(10, 5, 'A', fg: Color.red, attr: Attribute::Bold)
  # termisu.set_cell(11, 5, grapheme: "e\u0301")
  # termisu.set_cell(12, 5, ch: '!')
  # termisu.render # Apply changes
  # ```
  # Keep this keyword typed so symbol literals autocast before forwarding.
  def set_cell(*args, underline_style : UnderlineStyle = UnderlineStyle::None, **options) : Bool
    @terminal.set_cell(*args, **options, underline_style: underline_style)
  end

  # Scrolls full rows between zero-based inclusive bounds on the next render.
  # Positive lines move content up, negative down. Exposed rows become default cells.
  # Raises ArgumentError for reversed or out-of-bounds rows.
  delegate scroll_rows, to: @terminal

  # Retain a viewport overlay. See `Terminal#place_image` for limits and geometry.
  # ```
  # ui.place_image(0, image, x: 2, y: 1, columns: 10, rows: 4)
  # ui.render
  # ui.delete_image(0)
  # ui.render
  # ```
  def place_image(slot : Int32, image : Graphics::Image, *, x : Int32, y : Int32,
                  columns : Int32, rows : Int32, protocol : Graphics::Protocol? = nil,
                  cell_pixels : Tuple(Int32, Int32)? = nil) : Nil
    @terminal.place_image(slot, image, x: x, y: y, columns: columns, rows: rows,
      protocol: protocol, cell_pixels: cell_pixels)
  end

  delegate delete_image, to: @terminal

  # Prefer terminal line graphics for supported single-line box glyphs (default: false).
  delegate acs?, :acs=, to: @terminal

  # OSC 8 output defaults to true. Disable it for plain labels without losing cell links.
  delegate hyperlinks?, :hyperlinks=, to: @terminal

  # Clears the cell buffer (fills with spaces).
  #
  # Note: This clears the buffer, not the screen. Call render() to apply.
  def clear
    @terminal.clear_cells
  end

  # Renders cell buffer changes to the screen.
  #
  # Only cells that have changed since the last render are redrawn (diff-based).
  # This is more efficient than clear_screen + write for partial updates.
  delegate render, to: @terminal

  # Forces a full redraw of all cells.
  #
  # Useful after terminal resize or screen corruption.
  delegate sync, to: @terminal

  # --- Cursor Control ---

  # Sets cursor position and makes it visible.
  def set_cursor(
    x : Int32,
    y : Int32,
    visible : Bool? = true,
    blink : Bool? = nil,
    shape : Terminal::Cursor::Shape? = nil,
  )
    @terminal.move_cursor(x, y)
    visible ? show_cursor : hide_cursor unless visible.nil?
    blink ? @terminal.enable_cursor_blink : @terminal.disable_cursor_blink unless blink.nil?
    @terminal.cursor_shape = shape unless shape.nil?
  end

  # Hides the cursor.
  delegate hide_cursor, to: @terminal

  # Shows the cursor.
  delegate show_cursor, to: @terminal

  # --- Input Operations ---

  # Temporarily gives the calling fiber exclusive access to raw terminal input.
  #
  # Termisu normally owns input through its event parser. Raw reads must happen
  # inside this block so the parser can be stopped and fully quiesced first.
  # Event parsing resumes when the outermost lease ends, including when the
  # block raises.
  #
  # ```
  # termisu.with_raw_input do
  #   if termisu.wait_for_input(1000)
  #     byte = termisu.read_byte
  #   end
  # end
  # ```
  def with_raw_input(&)
    fiber = acquire_raw_input
    begin
      yield
    ensure
      release_raw_input(fiber)
    end
  end

  private def acquire_raw_input : Fiber
    fiber = Fiber.current

    @input_ownership_lock.synchronize do
      raise InputOwnershipError.new("raw input cannot be leased after Termisu is closed") if @closed.get

      if owner = @raw_input_owner
        unless owner.same?(fiber)
          raise InputOwnershipError.new("raw input is already leased by another fiber")
        end
        @raw_input_depth += 1
      else
        # Raw ownership and mode scopes share one parser-pause depth. The first
        # owner stops the parser; overlap in either direction only increments
        # the depth and cannot produce a second stop/restart cycle.
        @input_source.stop if @input_pause_depth == 0
        unless @input_source.prepare_raw_handoff
          start_input_processing_if_unpaused
          raise InputOwnershipError.new(
            "raw input cannot be leased while the event parser retains input; " \
            "finish the pending event and retry",
          )
        end

        @raw_input_owner = fiber
        @raw_input_depth = 1
        @input_pause_depth += 1
      end
    end

    fiber
  end

  # Reads a single raw byte. Must be called inside `with_raw_input`.
  def read_byte : UInt8?
    ensure_raw_input_owner("read_byte")
    @reader.read_byte
  end

  # Reads exactly *count* raw bytes. Must be called inside `with_raw_input`.
  def read_bytes(count : Int32) : Bytes?
    ensure_raw_input_owner("read_bytes")
    @reader.read_bytes(count)
  end

  # Peeks at the next raw byte. Must be called inside `with_raw_input`.
  def peek_byte : UInt8?
    ensure_raw_input_owner("peek_byte")
    @reader.peek_byte
  end

  # Checks if raw input data is available. Must be called inside
  # `with_raw_input`.
  def input_available? : Bool
    ensure_raw_input_owner("input_available?")
    @reader.available?
  end

  # Waits for raw input data with a timeout in milliseconds. Must be called
  # inside `with_raw_input`.
  def wait_for_input(timeout_ms : Int32) : Bool
    ensure_raw_input_owner("wait_for_input")
    @reader.wait_for_data(timeout_ms)
  end

  private def ensure_raw_input_owner(operation : String) : Nil
    owns_input = @input_ownership_lock.synchronize do
      @raw_input_owner.try(&.same?(Fiber.current)) || false
    end
    return if owns_input

    raise InputOwnershipError.new(
      "#{operation} requires a raw input lease; call it inside Termisu#with_raw_input",
    )
  end

  private def release_raw_input(fiber : Fiber) : Nil
    @input_ownership_lock.synchronize do
      return unless @raw_input_owner.try(&.same?(fiber))

      @raw_input_depth -= 1
      return unless @raw_input_depth == 0

      @raw_input_owner = nil
      @input_pause_depth -= 1
      start_input_processing_if_unpaused
    end
  end

  # Starts the parser only when every input-pause owner has released it.
  # Must be called while holding `@input_ownership_lock`.
  private def start_input_processing_if_unpaused : Nil
    return unless @input_pause_depth == 0
    return unless @raw_input_owner.nil?
    return if @closed.get

    @input_source.start(@event_loop.output)
  end

  # --- Event-Based Input API ---

  # Polls for the next event, blocking until one is available.
  #
  # This is the recommended way to handle events. Returns structured
  # Event objects (Event::Key, Event::Mouse, Event::Resize, Event::Tick)
  # from the unified Event::Loop channel.
  #
  # Blocks indefinitely until an event arrives.
  #
  # Example:
  # ```
  # loop do
  #   event = termisu.poll_event
  #   case event
  #   when Termisu::Event::Key
  #     break if event.ctrl_c? || event.key.escape?
  #   when Termisu::Event::Resize
  #     # Buffer size is already updated to match the new terminal size.
  #     termisu.sync # Redraw after resize
  #   when Termisu::Event::Tick
  #     # Animation frame
  #   end
  #   termisu.render
  # end
  # ```
  def poll_event : Event::Any
    prepare_event(@event_loop.output.receive)
  end

  # Polls for an event with timeout.
  #
  # Returns an Event or nil if timeout expires.
  #
  # Parameters:
  # - timeout: Maximum time to wait for an event
  #
  # Example:
  # ```
  # if event = termisu.poll_event(100.milliseconds)
  #   # Handle event
  # else
  #   # No event within timeout - do other work
  # end
  # ```
  def poll_event(timeout : Time::Span) : Event::Any?
    select
    when event = @event_loop.output.receive
      prepare_event(event)
    when timeout(timeout)
      nil
    end
  end

  # Polls for an event with timeout in milliseconds.
  #
  # Parameters:
  # - timeout_ms: Timeout in milliseconds (0 for non-blocking)
  def poll_event(timeout_ms : Int32) : Event::Any?
    return try_poll_event if timeout_ms == 0
    poll_event(timeout_ms.milliseconds)
  end

  # Tries to poll for an event without blocking.
  #
  # Returns an event if one is immediately available, or nil otherwise.
  # This uses Crystal's `select/else` for true non-blocking behavior,
  # making it ideal for game loops or fiber-based architectures.
  #
  # Example:
  # ```
  # # Game loop pattern
  # loop do
  #   while event = termisu.try_poll_event
  #     case event
  #     when Termisu::Event::Key
  #       break if event.key.escape?
  #     end
  #   end
  #
  #   # Update game state
  #   update_game()
  #   termisu.render
  #   sleep 16.milliseconds
  # end
  # ```
  def try_poll_event : Event::Any?
    select
    when event = @event_loop.output.receive
      prepare_event(event)
    else
      nil
    end
  end

  # Keep terminal-backed state synchronized with incoming events before
  # user code sees them. Resize events must update the internal cell buffer
  # immediately so subsequent set_cell calls can address the new dimensions.
  private def prepare_event(event : Event::Any) : Event::Any
    if resize = event.as?(Event::Resize)
      @terminal.resize(resize.width, resize.height)
    end

    event
  end

  # Waits for and returns the next event (blocking).
  #
  # Alias for `poll_event` without timeout. Blocks until an event
  # is available from any source.
  #
  # Example:
  # ```
  # event = termisu.wait_event
  # puts "Got event: #{event}"
  # ```
  def wait_event : Event::Any
    poll_event
  end

  # Yields each event as it becomes available.
  #
  # Blocks waiting for each event. Use this for simple event loops.
  #
  # Example:
  # ```
  # termisu.each_event do |event|
  #   case event
  #   when Termisu::Event::Key
  #     break if event.key.escape?
  #   when Termisu::Event::Tick
  #     # Animation frame
  #   end
  #   termisu.render
  # end
  # ```
  def each_event(&)
    loop do
      yield poll_event
    end
  end

  # Yields each event with timeout between events.
  #
  # If no event arrives within timeout, yields nothing and continues.
  # Useful when you need to do periodic work between events.
  #
  # Parameters:
  # - timeout: Maximum time to wait for each event
  #
  # Example:
  # ```
  # termisu.each_event(100.milliseconds) do |event|
  #   # Process event
  # end
  # # Can do other work between events when timeout expires
  # ```
  def each_event(timeout : Time::Span, &)
    loop do
      if event = poll_event(timeout)
        yield event
      end
    end
  end

  # Yields each event with timeout in milliseconds.
  def each_event(timeout_ms : Int32, &)
    each_event(timeout_ms.milliseconds) { |event| yield event }
  end

  # --- Timer Support ---

  # Enables the sleep-based timer source for animation and game loops.
  #
  # When enabled, Tick events are emitted at the specified interval.
  # Default interval is 16ms (~60 FPS).
  #
  # Note: The sleep-based timer has ~5ms overhead per frame due to
  # processing time not being compensated. For more precise timing,
  # use `enable_system_timer` which uses kernel-level timers.
  #
  # Parameters:
  # - interval: Time between tick events (default: 16ms for 60 FPS)
  #
  # Example:
  # ```
  # termisu.enable_timer(16.milliseconds) # 60 FPS
  #
  # termisu.each_event do |event|
  #   case event
  #   when Termisu::Event::Tick
  #     # Update animation state
  #     termisu.render
  #   when Termisu::Event::Key
  #     break if event.key.escape?
  #   end
  # end
  #
  # termisu.disable_timer
  # ```
  def enable_timer(interval : Time::Span = 16.milliseconds) : self
    return self if @timer_source

    register_timer(Event::Source::Timer.new(interval))
    lifecycle_log { Log.debug { "Timer enabled with interval: #{interval}" } }

    self
  end

  # Enables the kernel-level system timer for precise animation timing.
  #
  # Uses platform-specific timers for high-precision tick events:
  # - Linux: timerfd with epoll (<1ms precision)
  # - macOS/BSD: kqueue EVFILT_TIMER
  # - Fallback: monotonic clock with poll
  #
  # The SystemTimer compensates for processing time, maintaining consistent
  # frame rates. It also provides `missed_ticks` count for detecting dropped
  # frames when processing takes longer than the interval.
  #
  # Parameters:
  # - interval: Time between tick events (default: 16ms for 60 FPS)
  #
  # Example:
  # ```
  # termisu.enable_system_timer(16.milliseconds) # 60 FPS with kernel timing
  #
  # termisu.each_event do |event|
  #   case event
  #   when Termisu::Event::Tick
  #     if event.missed_ticks > 0
  #       puts "Dropped #{event.missed_ticks} frame(s)"
  #     end
  #     termisu.render
  #   when Termisu::Event::Key
  #     break if event.key.escape?
  #   end
  # end
  #
  # termisu.disable_timer
  # ```
  def enable_system_timer(interval : Time::Span = 16.milliseconds) : self
    return self if @timer_source

    register_timer(Event::Source::SystemTimer.new(interval))
    lifecycle_log { Log.debug { "SystemTimer enabled with interval: #{interval}" } }

    self
  end

  private def register_timer(timer : Event::Source::Timer | Event::Source::SystemTimer) : Nil
    # Reserve the slot before system timer startup can yield.
    @timer_source = timer
    @event_loop.add_source(timer)
  rescue error
    @timer_source = nil if @timer_source.same?(timer)
    raise error
  end

  # Disables the timer source.
  #
  # Stops Tick events from being emitted. Safe to call when timer
  # is already disabled.
  def disable_timer : self
    if timer = @timer_source
      begin
        @event_loop.remove_source(timer)
      ensure
        @timer_source = nil if @timer_source.same?(timer)
      end
      lifecycle_log { Log.debug { "Timer disabled" } }
    end

    self
  end

  # Returns true if the timer is currently enabled.
  def timer_enabled? : Bool
    !@timer_source.nil?
  end

  # Sets the timer interval.
  #
  # Can be called while timer is running to change the interval dynamically.
  # Raises if timer is not enabled.
  #
  # Parameters:
  # - interval: New interval between tick events
  #
  # Example:
  # ```
  # termisu.enable_timer
  # termisu.timer_interval = 8.milliseconds # 120 FPS
  # ```
  def timer_interval=(interval : Time::Span) : Time::Span
    source = @timer_source
    raise "Timer not enabled. Call enable_timer or enable_system_timer first." unless source
    source.interval = interval
  end

  # Returns the current timer interval, or nil if timer is disabled.
  def timer_interval : Time::Span?
    @timer_source.try(&.interval)
  end

  # --- Custom Event Source API ---

  # Adds a custom event source to the event loop.
  #
  # Custom sources must extend `Event::Source` and implement the abstract
  # interface: `#start(channel)`, `#stop`, `#running?`, and `#name`.
  #
  # If the event loop is already running, the source is started immediately.
  # Events from the source will appear in `poll_event` alongside built-in events.
  #
  # Parameters:
  # - source: An Event::Source implementation
  #
  # Returns self for method chaining.
  #
  # Example:
  # ```
  # class NetworkSource < Termisu::Event::Source
  #   def start(output)
  #     # Start listening for network events
  #   end
  #
  #   def stop
  #     # Stop listening
  #   end
  #
  #   def running? : Bool
  #     @running
  #   end
  #
  #   def name : String
  #     "network"
  #   end
  # end
  #
  # termisu.add_event_source(NetworkSource.new)
  # ```
  def add_event_source(source : Event::Source) : self
    @event_loop.add_source(source)
    Log.debug { "Added custom event source: #{source.name}" }
    self
  end

  # Removes a custom event source from the event loop.
  #
  # Running sources and sources with pending run cleanup are stopped before removal.
  # Never-started sources are not stopped unless they explicitly require cleanup.
  # Removing a source that isn't registered is a no-op.
  #
  # Parameters:
  # - source: The Event::Source to remove
  #
  # Returns self for method chaining.
  def remove_event_source(source : Event::Source) : self
    @event_loop.remove_source(source)
    Log.debug { "Removed custom event source: #{source.name}" }
    self
  end

  # --- Terminal Mode API ---

  # Returns the current terminal mode, or nil if not yet set.
  delegate current_mode, to: @terminal

  # Executes a block with specific terminal mode, restoring previous mode after.
  #
  # Mode scopes are fiber-reentrant: nesting in the calling fiber is supported.
  # Scopes entered by other fibers wait until the complete active scope,
  # including its user block and restoration, has returned. Consequently, a
  # mode block must not wait for another fiber to enter a mode scope or close
  # this instance; those wait cycles cannot complete. Calling close directly
  # from the owning block is rejected before teardown.
  #
  # This is the recommended way to temporarily switch modes for operations
  # like shell-out or password input. Handles:
  # - Event loop coordination (pauses input for user-interactive modes)
  # - Mode switching via Terminal (which handles termios, screen, cursor)
  # - Automatic restoration on block exit or exception
  #
  # Parameters:
  # - mode: Terminal::Mode to use within the block
  # - preserve_screen: If false (default) and mode is canonical, exits alternate
  #   screen during block. If true, stays in alternate screen.
  #
  # Example:
  # ```
  # termisu.with_mode(Terminal::Mode.cooked) do
  #   system("vim file.txt")
  # end
  # # Terminal state fully restored
  # ```
  def with_mode(mode : Terminal::Mode, preserve_screen : Bool = false, &)
    @mode_scope_gate.synchronize do
      raise Termisu::Error.new("cannot enter a terminal mode scope after Termisu is closed") if @closed.get

      lifecycle_log { Log.debug { "Termisu.with_mode: #{mode}, preserve_screen: #{preserve_screen}" } }

      # Terminal::Mode.raw uses the zero-valued None member, so every other mode
      # needs input processing paused to avoid conflicts between our input reader
      # and direct STDIN access.
      owns_input_pause = mode != Terminal::Mode::None
      previous_mode = @terminal.current_mode
      pause_input_processing if owns_input_pause

      entered = false
      begin
        @terminal.with_mode(mode, preserve_screen) do
          entered = true
          emit_mode_change(mode, previous_mode)
          yield
        end
      ensure
        if entered && (restored_mode = @terminal.current_mode)
          emit_mode_change(restored_mode, mode)
        end
        resume_input_processing if owns_input_pause
        lifecycle_log { Log.debug { "Termisu.with_mode: restored" } }
      end
    end
  end

  # Executes a block with cooked (shell-like) mode.
  #
  # Cooked mode enables canonical input, echo, and signal handling -
  # ideal for shell-out operations where the subprocess needs full
  # terminal control.
  #
  # Event loop input processing is paused during the block to avoid
  # conflicts with the shell or subprocess.
  #
  # Example:
  # ```
  # termisu.with_cooked_mode do
  #   system("vim file.txt")
  # end
  # # Back to TUI mode, event loop active
  # ```
  def with_cooked_mode(preserve_screen : Bool = false, &)
    with_mode(Terminal::Mode.cooked, preserve_screen) { yield }
  end

  # Executes a block with cbreak mode.
  #
  # Windows raises NotImplementedError because noncanonical echo is unsupported.
  # Cbreak mode provides character-by-character input with echo and
  # signal handling. Useful for interactive prompts within a TUI.
  #
  # Event loop input processing is paused during the block.
  #
  # Example:
  # ```
  # termisu.with_cbreak_mode do
  #   print "Press any key: "
  #   key = STDIN.read_char
  # end
  # ```
  def with_cbreak_mode(preserve_screen : Bool = true, &)
    with_mode(Terminal::Mode.cbreak, preserve_screen) { yield }
  end

  # Executes a block with password input mode.
  #
  # Password mode enables canonical (line-buffered) input with signal
  # handling but disables echo. Perfect for secure password entry.
  #
  # Example:
  # ```
  # password = termisu.with_password_mode do
  #   print "Password: "
  #   gets
  # end
  # ```
  def with_password_mode(preserve_screen : Bool = true, &)
    with_mode(Terminal::Mode.password, preserve_screen) { yield }
  end

  # Suspends TUI mode for shell-out or external program execution.
  #
  # This is an alias for `with_cooked_mode` that makes the intent clearer
  # when temporarily handing control to a shell or external program.
  #
  # Handles:
  # - Exits alternate screen (shows normal terminal with scrollback)
  # - Switches to cooked mode (line buffering, echo, signals)
  # - Pauses event loop input processing
  # - Restores everything on block exit
  #
  # Example:
  # ```
  # termisu.suspend do
  #   system("vim file.txt")
  # end
  # # TUI fully restored
  # ```
  def suspend(&)
    with_cooked_mode(preserve_screen: false) { yield }
  end

  # Suspends TUI mode with option to preserve alternate screen.
  #
  # Parameters:
  # - preserve_screen: If true, stays in alternate screen during suspension.
  #   Useful for brief prompts that don't need scrollback access.
  #
  # Example:
  # ```
  # termisu.suspend(preserve_screen: true) do
  #   print "Continue? [y/n]: "
  #   answer = gets
  # end
  # ```
  def suspend(preserve_screen : Bool, &)
    with_cooked_mode(preserve_screen) { yield }
  end

  # Pauses input processing for mode transitions.
  #
  # Stop and clear are edge-triggered. Nested mode scopes and overlapping raw
  # leases only increase the shared depth, leaving the parser quiesced once.
  private def pause_input_processing
    lifecycle_log { Log.debug { "Pausing input processing" } }
    @input_ownership_lock.synchronize do
      if @input_pause_depth == 0
        @input_source.stop
        @reader.clear_buffer if @raw_input_owner.nil?
      end
      @input_pause_depth += 1
    end
  end

  # Resumes input processing after mode transitions.
  #
  # Clears stale direct input and restarts the parser only on the final 1 -> 0
  # transition. An active raw owner's buffer is always left intact.
  private def resume_input_processing
    lifecycle_log { Log.debug { "Resuming input processing" } }
    @input_ownership_lock.synchronize do
      return if @input_pause_depth == 0

      if @input_pause_depth == 1
        @reader.clear_buffer if @raw_input_owner.nil?
        @input_pause_depth = 0
        start_input_processing_if_unpaused
      else
        @input_pause_depth -= 1
      end
    end
  end

  # Emits a mode change event to the event loop.
  #
  # Non-blocking send to avoid deadlock if channel is full.
  private def emit_mode_change(mode : Terminal::Mode, previous_mode : Terminal::Mode?)
    event = Event::ModeChange.new(mode, previous_mode)
    lifecycle_log { Log.debug { "Emitting mode change event: #{previous_mode} -> #{mode}" } }

    # Non-blocking send - mode change events are informational
    select
    when @event_loop.output.send(event)
      # Event sent successfully
    else
      lifecycle_log { Log.debug { "Mode change event dropped (channel full)" } }
    end
  end

  # --- Mouse Support ---

  # Enables mouse input tracking.
  #
  # Once enabled, mouse events will be reported via poll_event.
  # Supports SGR extended protocol (mode 1006) for large terminals
  # and falls back to normal mode (1000) for compatibility.
  #
  # Example:
  # ```
  # termisu.enable_mouse
  # loop do
  #   if event = termisu.poll_event(100)
  #     case event
  #     when Termisu::Event::Mouse
  #       puts "Click at #{event.x},#{event.y}"
  #     end
  #   end
  # end
  # termisu.disable_mouse
  # ```
  delegate enable_mouse, disable_mouse, mouse_enabled?, to: @terminal

  # --- Enhanced Keyboard Support ---

  # Enables enhanced keyboard protocol for disambiguated key reporting.
  #
  # In standard terminal mode, certain keys are indistinguishable:
  # - Tab sends the same byte as Ctrl+I (0x09)
  # - Enter sends the same byte as Ctrl+M (0x0D)
  # - Backspace may send the same byte as Ctrl+H (0x08)
  #
  # Enhanced mode enables the Kitty keyboard protocol and/or modifyOtherKeys,
  # which report keys in a way that preserves the distinction.
  #
  # Note: Not all terminals support these protocols. Unsupported terminals
  # will silently ignore the escape sequences and continue with legacy mode.
  # Supported terminals include: Kitty, WezTerm, foot, Ghostty, recent xterm.
  #
  # Example:
  # ```
  # termisu.enable_enhanced_keyboard
  # loop do
  #   if event = termisu.poll_event(100)
  #     case event
  #     when Termisu::Event::Key
  #       # Now Ctrl+I and Tab are distinguishable!
  #       if event.ctrl? && event.key.lower_i?
  #         puts "Ctrl+I pressed"
  #       elsif event.key.tab?
  #         puts "Tab pressed"
  #       end
  #     end
  #   end
  # end
  # termisu.disable_enhanced_keyboard
  # ```
  delegate enable_enhanced_keyboard, disable_enhanced_keyboard, enhanced_keyboard?, to: @terminal

  # --- Bracketed Paste Support ---

  # Enables bracketed paste mode.
  #
  # Pastes are then delimited by `Key::PasteStart` and `Key::PasteEnd` events,
  # and the terminal delivers the bytes between them verbatim instead of
  # translating line endings the way it does for typed input.
  #
  # This is the only reliable way to tell a paste from typing. A pasted CRLF
  # otherwise arrives as the very bytes Enter produces, and some terminals turn
  # the LF into a second CR — one pasted line break then looks identical to two
  # deliberate Enters, so no inspection of the content can separate them.
  #
  # Termisu delivers key events, not raw bytes. CR and LF are `Key::Enter`
  # with `char` set to '\r' and '\n' respectively. Other controls retain their
  # usual key mappings (e.g. Ctrl+C); ESC outside the end marker is literal.
  # Handle pasted keys as content before checking application shortcuts.
  #
  # Note: terminals that don't implement mode 2004 ignore the request, and no
  # markers ever arrive — the same behavior as leaving it disabled.
  #
  # Example:
  # ```
  # termisu.enable_bracketed_paste
  # pasting = false
  # termisu.each_event do |event|
  #   case event
  #   when Termisu::Event::Key
  #     case event.key
  #     when .paste_start? then pasting = true
  #     when .paste_end?   then pasting = false
  #     else                    handle(event, pasted: pasting)
  #     end
  #   end
  # end
  # ```
  delegate enable_bracketed_paste, disable_bracketed_paste, bracketed_paste?, to: @terminal

  # Opt in to Event::Focus reports. Raw input leases still receive unparsed bytes.
  delegate enable_focus_tracking, disable_focus_tracking, focus_tracking?, to: @terminal

  # The title assigned to the Terminal's window
  delegate title, :title=, to: @terminal
end

require "./termisu/*"
