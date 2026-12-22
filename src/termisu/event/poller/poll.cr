# POSIX poll-based event poller (fallback).
#
# Provides portable event handling using the POSIX poll() syscall
# with software-based timer implementation using monotonic clock.
require "../../time_compat"
require "../../system/readiness"

#
# ## Features
#
# - Works on all POSIX-compliant systems
# - Software-based timers using Time.instant
# - Automatic timeout calculation for timer precision
#
# ## Timer Implementation
#
# Timers are tracked as monotonic clock deadlines. The poll timeout
# is calculated as the minimum of user timeout and next timer deadline.
# This provides reasonable timer precision (~1ms) on most systems.
#
# ## Trade-offs
#
# Less efficient than epoll/kqueue:
# - O(n) fd scanning vs O(1) for epoll
# - Software timers vs kernel timers
# - More syscalls when idle
#
# Use Linux or Kqueue backends when available.

class Termisu::Event::Poller::Poll < Termisu::Event::Poller
  Log = Termisu::Logs::Event

  # Internal timer state using monotonic clock
  private struct TimerState
    getter interval : Time::Span
    getter next_deadline : MonotonicTime
    getter? repeating : Bool

    def initialize(@interval : Time::Span, @repeating : Bool)
      @next_deadline = monotonic_now + @interval
    end

    # Anchors the deadline at a caller-provided clock snapshot,
    # avoiding an extra clock read on the timer re-arm path.
    def initialize(@interval : Time::Span, @repeating : Bool, now : MonotonicTime)
      @next_deadline = now + @interval
    end

    # Creates a new state with the deadline anchored at *now*
    def reset(now : MonotonicTime) : TimerState
      TimerState.new(@interval, @repeating, now)
    end
  end

  @fds : Array(Termisu::System::Poll::Pollfd)
  @timers : Hash(UInt64, TimerState)
  @next_timer_id : UInt64
  @closed : Bool

  def initialize
    @fds = [] of Termisu::System::Poll::Pollfd
    @timers = {} of UInt64 => TimerState
    @next_timer_id = 0_u64
    @closed = false
    Log.debug { "Poll fallback poller created" }
  end

  def register_fd(fd : Int32, events : FDEvents) : Nil
    raise "Poller is closed" if @closed

    {% if flag?(:win32) %}
      raise NotImplementedError.new("Generic descriptor polling is not supported on Windows")
    {% else %}
      # Check if already registered and update
      # NOTE: Structs are value types - must replace the entire element
      existing_idx = @fds.index { |pfd| pfd.fd == fd }
      if existing_idx
        updated = @fds[existing_idx]
        updated.events = events_to_poll(events)
        @fds[existing_idx] = updated
      else
        pollfd = Termisu::System::Poll::Pollfd.new
        pollfd.fd = fd
        pollfd.events = events_to_poll(events)
        pollfd.revents = 0
        @fds << pollfd
      end
      Log.debug { "Registered fd=#{fd} for events=#{events}" }
    {% end %}
  end

  def unregister_fd(fd : Int32) : Nil
    return if @closed
    {% if flag?(:win32) %}
      raise NotImplementedError.new("Generic descriptor polling is not supported on Windows")
    {% else %}
      @fds.reject! { |pfd| pfd.fd == fd }
      Log.debug { "Unregistered fd=#{fd}" }
    {% end %}
  end

  def add_timer(interval : Time::Span, repeating : Bool = true) : TimerHandle
    raise "Poller is closed" if @closed

    id = @next_timer_id
    @next_timer_id &+= 1
    @timers[id] = TimerState.new(interval, repeating)
    Log.debug { "Added timer id=#{id} interval=#{interval} repeating=#{repeating}" }
    TimerHandle.new(id)
  end

  def modify_timer(handle : TimerHandle, interval : Time::Span) : Nil
    raise "Poller is closed" if @closed

    state = @timers[handle.id]?
    unless state
      raise ArgumentError.new("Invalid timer handle: #{handle.id}")
    end

    @timers[handle.id] = TimerState.new(interval, state.repeating?)
    Log.debug { "Modified timer id=#{handle.id} new_interval=#{interval}" }
  end

  def remove_timer(handle : TimerHandle) : Nil
    return if @closed

    @timers.delete(handle.id)
    Log.debug { "Removed timer id=#{handle.id}" }
  end

  def wait : PollResult?
    wait_internal(nil)
  end

  def wait(timeout : Time::Span) : PollResult?
    wait_internal(timeout)
  end

  def close : Nil
    return if @closed
    @closed = true

    @fds.clear
    @timers.clear
    Log.debug { "Poll fallback poller closed" }
  end

  # Internal wait with optional timeout
  private def wait_internal(user_timeout : Time::Span?) : PollResult?
    return nil if @closed

    # Record deadline at method entry to honor user timeout across loop iterations
    deadline = user_timeout ? monotonic_now + user_timeout : nil

    loop do
      # Single clock snapshot per phase; shared by all pre-poll checks
      now = monotonic_now

      # Check for ready events (timers or fds) before polling
      if ready = check_ready_events(now, deadline)
        return ready
      end

      # A zero wait still samples the kernel once before the post-poll deadline check.
      return nil if user_timeout != 0.nanoseconds && deadline_expired?(deadline, now)

      # Calculate effective timeout (factors in both deadline and timer deadlines)
      timeout_ms = calculate_timeout(deadline, now)

      # poll() syscall
      result = poll_with_eintr(timeout_ms)
      raise IO::Error.from_errno("poll") if result < 0

      # Check for ready events after poll (fresh snapshot — poll may have blocked)
      now = monotonic_now
      if ready = check_ready_events(now, deadline)
        return ready
      end

      # Check for timeout (no events, no timers, deadline passed)
      return nil if deadline_expired?(deadline, now)
      # A capped poll may have covered only part of a long user timeout.
      return nil if result == 0 && @timers.empty? && timeout_ms != Int32::MAX

      # No events found, continue polling
      # This can happen if timeout was from timer calculation
      # but timer hasn't quite expired yet due to timing variance.
      # Ready checks use a snapshot taken just before/after poll, so an
      # event landing in that window is caught on the next iteration.
    end
  end

  # Checks if the user-supplied deadline has expired
  private def deadline_expired?(deadline : MonotonicTime?, now : MonotonicTime) : Bool
    return false unless deadline
    now >= deadline
  end

  # Checks for any ready events: expired timers first, then readable fds.
  #
  # *deadline* is the user-supplied deadline (nil for an unbounded wait). A timer
  # whose deadline lands after it is suppressed: a late poll() wakeup can push
  # *now* past both the user deadline and a not-yet-due timer, and returning that
  # timer would let it override an already-expired user timeout (BUG-011).
  private def check_ready_events(now : MonotonicTime, deadline : MonotonicTime?) : PollResult?
    if timer_result = check_expired_timers(now, deadline)
      return timer_result
    end
    check_fd_events
  end

  # Checks file descriptors for pending events from last poll() call
  private def check_fd_events : PollResult?
    @fds.each_with_index do |pfd, i|
      next if pfd.revents == 0
      type = poll_to_result_type(pfd.revents)
      # Struct is a value type — must write back to clear revents in the array
      cleared = pfd
      cleared.revents = 0
      @fds[i] = cleared
      return PollResult.new(type: type, fd: pfd.fd)
    end
    nil
  end

  # Calculates poll timeout based on timer deadlines and user deadline
  private def calculate_timeout(deadline : MonotonicTime?, now : MonotonicTime) : Int32
    return 0 if deadline_expired?(deadline, now)
    timer_timeout = timer_timeout_ms(now)

    # Calculate remaining time to user deadline
    user_ms = if deadline
                remaining = deadline - now
                remaining.total_milliseconds.clamp(0, Int32::MAX).to_i
              else
                nil
              end

    # Determine appropriate timeout based on timer and user timeout states
    if timer_timeout.nil? && user_ms.nil?
      # Both nil - infinite wait
      return -1
    end

    # At this point, at least one of timer_timeout or user_ms is non-nil
    if (u = user_ms).nil?
      timer_timeout.as(Int32)
    elsif (t = timer_timeout).nil?
      u
    else
      Math.min(t, u)
    end
  end

  # Returns timeout until next timer in milliseconds, or nil if no timers
  private def timer_timeout_ms(now : MonotonicTime) : Int32?
    return nil if @timers.empty?

    min_timeout = Int32::MAX

    @timers.each_value do |state|
      remaining = state.next_deadline - now
      ms = remaining.total_milliseconds.clamp(0, Int32::MAX).to_i
      min_timeout = ms if ms < min_timeout
    end

    min_timeout
  end

  # Checks for expired timers and returns result if found
  private def check_expired_timers(now : MonotonicTime, deadline : MonotonicTime?) : PollResult?
    return nil if @timers.empty?

    @timers.each do |id, state|
      next unless now >= state.next_deadline
      # A timer due only after the user deadline must not win over that deadline
      # when a late wakeup crosses both in the same snapshot.
      next if deadline && state.next_deadline > deadline

      expirations = calculate_expirations(state, now)

      if state.repeating?
        @timers[id] = state.reset(now)
      else
        @timers.delete(id)
      end

      return PollResult.new(
        type: PollResult::Type::Timer,
        timer_handle: TimerHandle.new(id),
        timer_expirations: expirations
      )
    end

    nil
  end

  # Calculates number of timer expirations (for missed ticks)
  private def calculate_expirations(state : TimerState, now : MonotonicTime) : UInt64
    return 1_u64 unless state.repeating?

    # How many intervals have passed since original deadline
    elapsed = now - (state.next_deadline - state.interval)
    (elapsed / state.interval).to_u64.clamp(1_u64, UInt64::MAX)
  end

  # Calls poll() with EINTR retry, respecting elapsed time so retries
  # do not extend the effective wait beyond the original timeout.
  private def poll_with_eintr(timeout_ms : Int32) : Int32
    remaining = timeout_ms
    loop do
      start = monotonic_now
      result = Termisu::System::Readiness.poll(@fds.to_unsafe, Termisu::System::Poll::NfdsT.new(@fds.size), remaining)
      if result < 0 && Errno.value == Errno::EINTR
        if remaining >= 0 # finite timeout — subtract elapsed time
          elapsed = (monotonic_now - start).total_milliseconds.clamp(0, remaining).to_i
          remaining -= elapsed
          return 0 if remaining <= 0 # timeout expired during retries
        end
        next
      end
      return result
    end
  end

  # Converts FDEvents to poll event mask
  private def events_to_poll(events : FDEvents) : Int16
    result = 0_i16
    result |= Termisu::System::Poll::POLLIN if events.read?
    result |= Termisu::System::Poll::POLLOUT if events.write?
    result
  end

  # Converts poll revents to PollResult::Type
  private def poll_to_result_type(revents : Int16) : PollResult::Type
    if (revents & (Termisu::System::Poll::POLLERR | Termisu::System::Poll::POLLNVAL)) != 0
      PollResult::Type::FDError
    elsif (revents & Termisu::System::Poll::POLLHUP) != 0
      # Hangup - treat as error for consistency
      PollResult::Type::FDError
    elsif (revents & Termisu::System::Poll::POLLOUT) != 0
      PollResult::Type::FDWritable
    elsif (revents & Termisu::System::Poll::POLLIN) != 0
      PollResult::Type::FDReadable
    else
      # Unknown event - treat as error
      PollResult::Type::FDError
    end
  end
end
