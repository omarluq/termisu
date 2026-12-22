# Input reader abstraction for terminal I/O.
#
# Provides buffered, non-blocking input operations with support
# for peeking, timeouts, and availability checking.
#
# EINTR Handling:
# All system calls (select, read) are wrapped with retry logic to handle
# interrupted system calls (EINTR). This ensures reliable operation when
# signals are delivered during I/O operations.
#
# Example:
# ```
# terminal = Termisu::Terminal.new
# reader = Termisu::Reader.new(terminal.infd)
#
# if byte = reader.read_byte
#   puts "Read: #{byte.chr}"
# end
#
# reader.close
# ```
require "./time_compat"
require "./system/readiness"

{% if flag?(:win32) %}
  require "./system/console/input"
  require "./system/console/readiness_lease"
{% end %}

class Termisu::Reader
  Log = Termisu::Logs::Reader
  @fd : IO::FileDescriptor::Handle
  @buffer : Bytes
  @buffer_pos : Int32 = 0
  @buffer_len : Int32 = 0
  @eof : Bool = false

  {% if flag?(:win32) %}
    @console_input : System::Console::Input
  {% end %}

  # Maximum retry attempts for EINTR before giving up.
  # This prevents infinite loops in pathological signal storms.
  MAX_EINTR_RETRIES = 100

  # Creates a new reader for the given file descriptor.
  #
  # - `fd` - Borrowed input descriptor. Its owner must keep it open while in use and close it afterward.
  # - `buffer_size` - Positive internal buffer size (default: 128 bytes)
  # On Windows, output_fd optionally supplies the borrowed screen buffer used
  # to map native mouse positions to viewport coordinates; otherwise they are buffer-relative.
  {% if flag?(:win32) %}
    def initialize(@fd : IO::FileDescriptor::Handle, buffer_size : Int32 = 128, *, output_fd : IO::FileDescriptor::Handle? = nil)
      raise ArgumentError.new("buffer_size must be positive") unless buffer_size > 0
      @buffer = Bytes.new(buffer_size)
      @console_input = System::Console::Input.new(@fd, output_fd)
      Log.debug { "Reader initialized: fd=#{@fd}, buffer_size=#{buffer_size}" }
    end
  {% else %}
    def initialize(@fd : IO::FileDescriptor::Handle, buffer_size : Int32 = 128)
      raise ArgumentError.new("buffer_size must be positive") unless buffer_size > 0
      @buffer = Bytes.new(buffer_size)
      Log.debug { "Reader initialized: fd=#{@fd}, buffer_size=#{buffer_size}" }
    end
  {% end %}

  # Whether the last buffer fill reached EOF. This may be temporary on live inputs.
  def eof? : Bool
    @eof
  end

  # Reads a single byte from the input.
  #
  # Returns `nil` if no data is available or on EOF.
  # This is a non-blocking operation when the terminal is in raw mode.
  def read_byte : UInt8?
    fill_buffer if @buffer_pos >= @buffer_len
    consume_buffered_byte
  end

  # Reads a single byte, waiting at most `timeout_ms` for the file descriptor.
  #
  # Bytes already in the internal buffer are consumed even when the timeout is
  # zero. This lets callers apply an absolute deadline without abandoning bytes
  # that arrived in the same read as an earlier byte.
  def read_byte(timeout_ms : Int32) : UInt8?
    return consume_buffered_byte if @buffer_pos < @buffer_len
    return unless wait_for_data(timeout_ms)

    fill_buffer
    consume_buffered_byte
  end

  # Reads exactly `count` bytes from the input.
  #
  # Returns `nil` if fewer than `count` bytes are available.
  # Blocks until all bytes are read or timeout occurs.
  def read_bytes(count : Int32) : Bytes?
    result = Bytes.new(count)
    bytes_read = 0

    while bytes_read < count
      byte = read_byte
      return unless byte
      result[bytes_read] = byte
      bytes_read += 1
    end

    result
  end

  # Peeks at the next byte without consuming it.
  #
  # Returns `nil` if no data is available.
  def peek_byte : UInt8?
    fill_buffer if @buffer_pos >= @buffer_len
    peek_buffered_byte
  end

  # Peeks at the next byte, waiting at most `timeout_ms` for the file descriptor.
  # Buffered bytes remain visible after the timeout has expired.
  def peek_byte(timeout_ms : Int32) : UInt8?
    return peek_buffered_byte if @buffer_pos < @buffer_len
    return unless wait_for_data(timeout_ms)

    fill_buffer
    peek_buffered_byte
  end

  # Checks if data is available for reading.
  #
  # Uses select(2) with zero timeout for non-blocking check.
  def available? : Bool
    return true if @buffer_pos < @buffer_len
    {% if flag?(:win32) %}
      return true if @console_input.buffered?
    {% end %}

    check_fd_readable(0)
  end

  # Waits for data with a timeout.
  #
  # - `timeout_ms` - Timeout in milliseconds
  #
  # Returns `true` if data becomes available, `false` on timeout.
  def wait_for_data(timeout_ms : Int32) : Bool
    return true if @buffer_pos < @buffer_len
    {% if flag?(:win32) %}
      return true if @console_input.buffered?
    {% end %}

    # Convert milliseconds to seconds and microseconds
    timeout_sec = timeout_ms // 1000
    timeout_usec = (timeout_ms % 1000) * 1000

    check_fd_readable(timeout_sec, timeout_usec)
  end

  # FD_SETSIZE limit for select(2). File descriptors >= this value
  # cannot be used with select() and require poll() as a fallback.
  FD_SETSIZE = 1024

  # Checks if file descriptor is readable using select(2) or poll(2).
  #
  # Falls back to poll(2) when fd >= FD_SETSIZE (1024) since select()
  # cannot handle high file descriptors.
  # Handles EINTR by retrying automatically.
  # Other errors raise Termisu::IOError.
  private def check_fd_readable(timeout_sec : Int32 = 0, timeout_usec : Int32 = 0) : Bool
    {% if flag?(:win32) %}
      timeout = timeout_sec.seconds + timeout_usec.microseconds
      if timeout <= Time::Span.zero
        handle = LibC::HANDLE.new(@fd)
        result = System::Console::C.WaitForMultipleObjects(1_u32, pointerof(handle), 0, 0_u32)
        case result
        when 0
          true
        when LibC::WAIT_TIMEOUT
          false
        else
          raise IO::Error.from_winerror("WaitForMultipleObjects(console input)")
        end
      else
        lease = System::Console::ReadinessLease.new(@fd)
        begin
          status = lease.wait(monotonic_now + timeout)
          raise lease.worker_error if lease.worker_failed?
          status == System::Console::ReadinessLease::Status::Ready
        ensure
          lease.close
        end
      end
    {% else %}
      if @fd >= FD_SETSIZE
        check_fd_readable_poll(timeout_sec, timeout_usec)
      else
        check_fd_readable_select(timeout_sec, timeout_usec)
      end
    {% end %}
  end

  # Checks readability using poll(2) for fd >= FD_SETSIZE.
  private def check_fd_readable_poll(timeout_sec : Int32, timeout_usec : Int32) : Bool
    original_timeout_ms = timeout_sec * 1000 + timeout_usec // 1000
    start = monotonic_now
    retries = 0

    loop do
      pollfd = uninitialized Termisu::System::Poll::Pollfd
      pollfd.fd = @fd
      pollfd.events = Termisu::System::Poll::POLLIN
      pollfd.revents = 0_i16

      # Compute remaining timeout from original start to avoid drift
      remaining_ms = remaining_timeout_ms(original_timeout_ms, start)

      result = Termisu::System::Readiness.poll(pointerof(pollfd), Termisu::System::Poll::NfdsT.new(1), remaining_ms)

      if result > 0
        revents = pollfd.revents
        if (revents & Termisu::System::Poll::POLLNVAL) != 0
          raise Termisu::IOError.new(Errno::EBADF, "Reader poll() reported POLLNVAL")
        end
        # As in the input worker, HUP can accompany POLLERR with trailing bytes.
        return true if (revents & Termisu::System::Poll::POLLHUP) != 0
        if (revents & Termisu::System::Poll::POLLERR) != 0
          # poll succeeded without setting errno; use synthetic EIO for standalone POLLERR.
          raise Termisu::IOError.new(Errno::EIO, "Reader poll() reported POLLERR (revents=#{revents})")
        end
        return (revents & Termisu::System::Poll::POLLIN) != 0
      elsif result == 0
        return false
      end

      # result < 0: error
      errno = Errno.value

      if errno.eintr?
        retries += 1
        if retries >= MAX_EINTR_RETRIES
          raise Termisu::IOError.new(errno, "Reader poll() failed")
        end

        # Check if timeout has expired during retries
        if remaining_timeout_ms(original_timeout_ms, start) == 0
          return false
        end

        next
      end

      raise Termisu::IOError.new(errno, "Reader poll() failed")
    end
  end

  # Checks readability using select(2) for fd < FD_SETSIZE.
  private def check_fd_readable_select(timeout_sec : Int32, timeout_usec : Int32) : Bool
    original_total_usec = timeout_sec.to_i64 * 1_000_000 + timeout_usec.to_i64
    start = monotonic_now
    retries = 0

    loop do
      timeval = uninitialized LibC::Timeval
      timeval.tv_sec = timeout_sec.to_i64
      timeval.tv_usec = timeout_usec.to_i64

      # Initialize fd_set - must be reset on each retry
      fd_set = uninitialized LibC::FdSet
      fd_set.fds_bits.fill(0_i64)
      word_index = @fd // 64
      bit_index = @fd % 64
      fd_set.fds_bits[word_index] = 1_i64 << bit_index

      result = LibC.select(@fd + 1, pointerof(fd_set), nil, nil, pointerof(timeval))

      if result >= 0
        return result > 0
      end

      # Handle error cases
      errno = Errno.value

      if errno.eintr?
        # Interrupted by signal - retry
        retries += 1
        if retries >= MAX_EINTR_RETRIES
          raise Termisu::IOError.select_failed(errno)
        end

        # Recompute remaining timeout
        remaining_usec = remaining_timeout_usec(original_total_usec, start)

        if remaining_usec == 0
          # Timeout expired during retry attempts
          return false
        end

        # Update timeout for next iteration
        timeout_sec = (remaining_usec // 1_000_000).to_i32
        timeout_usec = (remaining_usec % 1_000_000).to_i32
        next
      end

      # EBADF: Bad file descriptor - fd was closed or invalid
      # EINVAL: Invalid timeout or nfds
      # ENOMEM: Unable to allocate memory
      raise Termisu::IOError.select_failed(errno)
    end
  end

  private def consume_buffered_byte : UInt8?
    return if @buffer_pos >= @buffer_len

    byte = @buffer[@buffer_pos]
    @buffer_pos += 1
    byte
  end

  private def peek_buffered_byte : UInt8?
    return if @buffer_pos >= @buffer_len

    @buffer[@buffer_pos]
  end

  # Clears any buffered data.
  def clear_buffer
    @buffer_pos = 0
    @buffer_len = 0
    @eof = false
    {% if flag?(:win32) %}
      @console_input.clear
    {% end %}
  end

  # Discards buffered input without closing borrowed descriptors. Safe to call repeatedly.
  def close
    Log.debug { "Closing reader" }
    clear_buffer
  end

  # Fills the internal buffer from the file descriptor.
  #
  # Handles EINTR by retrying the read() call automatically.
  # Returns true if data was read, false on EOF or no data available.
  # Raises Termisu::IOError on unrecoverable errors.
  private def fill_buffer : Bool
    {% if flag?(:win32) %}
      @buffer_pos = 0
      @buffer_len = @console_input.read(@buffer)
      @eof = false
      @buffer_len > 0
    {% else %}
      retries = 0

      loop do
        bytes_read = LibC.read(@fd, @buffer, @buffer.size)

        if bytes_read > 0
          @buffer_pos = 0
          @buffer_len = bytes_read.to_i32
          @eof = false
          Termisu::Logs::Reader.trace { "fill_buffer: read #{bytes_read} bytes" }
          return true
        elsif bytes_read == 0
          # EOF
          @buffer_pos = 0
          @buffer_len = 0
          @eof = true
          Termisu::Logs::Reader.debug { "fill_buffer: EOF" }
          return false
        end

        # bytes_read < 0: error occurred
        errno = Errno.value

        if errno.eintr?
          # Interrupted by signal - retry
          retries += 1
          Termisu::Logs::Reader.trace { "fill_buffer: EINTR, retry #{retries}" }
          if retries >= MAX_EINTR_RETRIES
            Termisu::Logs::Reader.error { "fill_buffer: max EINTR retries exceeded" }
            raise Termisu::IOError.read_failed(errno)
          end
          next
        end

        if errno.eagain?
          # Non-blocking I/O would block - no data available
          @buffer_pos = 0
          @buffer_len = 0
          @eof = false
          return false
        end

        # EBADF: Bad file descriptor
        # EIO: I/O error
        # EISDIR: fd refers to a directory
        # Other errors are unrecoverable
        Termisu::Logs::Reader.error { "fill_buffer: read error #{errno}" }
        raise Termisu::IOError.read_failed(errno)
      end
    {% end %}
  end

  private def remaining_timeout_ms(original_timeout_ms : Int32, start : MonotonicTime) : Int32
    {original_timeout_ms - elapsed_milliseconds(start), 0}.max
  end

  private def remaining_timeout_usec(original_timeout_usec : Int64, start : MonotonicTime) : Int64
    {original_timeout_usec - elapsed_microseconds(start), 0_i64}.max
  end

  private def elapsed_milliseconds(start : MonotonicTime) : Int32
    (monotonic_now - start).total_milliseconds.to_i
  end

  private def elapsed_microseconds(start : MonotonicTime) : Int64
    elapsed_milliseconds(start).to_i64 * 1000
  end
end

# Add FdSet and related types to LibC if not already defined
lib LibC
  {% unless LibC.has_constant?(:FdSet) %}
    struct FdSet
      fds_bits : StaticArray(Int64, 16)
    end
  {% end %}

  {% unless LibC.has_constant?(:Timeval) %}
    struct Timeval
      tv_sec : Int64
      tv_usec : Int64
    end
  {% end %}

  fun select(nfds : Int32, readfds : FdSet*, writefds : FdSet*, errorfds : FdSet*, timeout : Timeval*) : Int32
end
