require "socket"
require "../../../spec_helper"

{% if flag?(:linux) %}
  require "../../../../src/termisu/testing/pty"
{% end %}

private def input_readiness_descriptors(source : Termisu::Event::Source::Input) : Array(Int32)
  lease = source.@lease || fail "input readiness lease not created"
  [
    lease.@input_fd,
    (lease.@wake_reader || fail("input wake reader not created")).fd,
    (lease.@wake_writer || fail("input wake writer not created")).fd,
    (lease.@control_reader || fail("input control reader not created")).fd,
    (lease.@control_writer || fail("input control writer not created")).fd,
  ]
end

private def receive_input_key(channel : Channel(Termisu::Event::Any),
                              wait : Time::Span = 200.milliseconds) : Termisu::Event::Key
  select
  when event = channel.receive
    event.as(Termisu::Event::Key)
  when timeout(wait)
    fail "Timeout waiting for input key event"
  end
end

private class ObservedInputParser < Termisu::Input::Parser
  getter parsed = Channel(Termisu::Event::Any).new(4)

  def poll_ready_event : Termisu::Event::Any?
    event = super
    @parsed.send(event) if event
    event
  end
end

private class RetainedFragmentParser < Termisu::Input::Parser
  @retained = Channel(Nil).new

  def poll_ready_event : Termisu::Event::Any?
    event = super
    if !@retained.closed? && (@fragment_deadline || @paste_deadline)
      # Hold only the first incomplete probe; let EIO expire it normally on restart.
      deadline = monotonic_now + 1.hour
      @fragment_deadline = deadline if @fragment_deadline
      @paste_deadline = deadline if @paste_deadline
      @retained.close
    end
    event
  end

  def wait_for_fragment : Nil
    select
    when @retained.receive?
    when timeout(500.milliseconds)
      fail "input fragment was not retained"
    end
  end

  def resume_timeout : Nil
    @fragment_deadline = monotonic_now + ESCAPE_TIMEOUT_MS.milliseconds
  end
end

private class FailingStartupInput < Termisu::Event::Source::Input
  getter errors = Channel(Termisu::IOError).new(1)

  private def drain_initial_buffer(output : Channel(Termisu::Event::Any), stop_signal : Channel(Nil)) : Nil
    raise Termisu::IOError.read_failed(Errno::EIO)
  end

  private def run_loop(output : Channel(Termisu::Event::Any), stop_signal : Channel(Nil), lease : ReadinessLease) : Nil
    super
  rescue error : Termisu::IOError
    @errors.send(error)
  end
end

describe Termisu::Event::Source::Input do
  describe "#initialize" do
    it "creates with reader and parser" do
      read_fd, write_fd = create_pipe
      begin
        reader = Termisu::Reader.new(read_fd)
        parser = Termisu::Input::Parser.new(reader)
        source = Termisu::Event::Source::Input.new(reader, parser)

        source.should be_a(Termisu::Event::Source)
        source.running?.should be_false
      ensure
        reader.try(&.close)
        LibC.close(read_fd)
        LibC.close(write_fd)
      end
    end

    it "is not running initially" do
      read_fd, write_fd = create_pipe
      begin
        reader = Termisu::Reader.new(read_fd)
        parser = Termisu::Input::Parser.new(reader)
        source = Termisu::Event::Source::Input.new(reader, parser)

        source.running?.should be_false
      ensure
        reader.try(&.close)
        LibC.close(read_fd)
        LibC.close(write_fd)
      end
    end
  end

  describe "#name" do
    it "returns 'input'" do
      read_fd, write_fd = create_pipe
      begin
        reader = Termisu::Reader.new(read_fd)
        parser = Termisu::Input::Parser.new(reader)
        source = Termisu::Event::Source::Input.new(reader, parser)

        source.name.should eq("input")
      ensure
        reader.try(&.close)
        LibC.close(read_fd)
        LibC.close(write_fd)
      end
    end
  end

  describe "#start" do
    it "sets running to true" do
      read_fd, write_fd = create_pipe
      begin
        reader = Termisu::Reader.new(read_fd)
        parser = Termisu::Input::Parser.new(reader)
        source = Termisu::Event::Source::Input.new(reader, parser)
        channel = Channel(Termisu::Event::Any).new(10)

        source.start(channel)
        source.running?.should be_true

        source.stop
        channel.close
      ensure
        reader.try(&.close)
        LibC.close(read_fd)
        LibC.close(write_fd)
      end
    end

    it "prevents double-start (idempotent)" do
      read_fd, write_fd = create_pipe
      begin
        reader = Termisu::Reader.new(read_fd)
        parser = Termisu::Input::Parser.new(reader)
        source = Termisu::Event::Source::Input.new(reader, parser)
        channel = Channel(Termisu::Event::Any).new(10)

        source.start(channel)
        source.running?.should be_true

        # Second start should be a no-op
        source.start(channel)
        source.running?.should be_true

        source.stop
        channel.close
      ensure
        reader.try(&.close)
        LibC.close(read_fd)
        LibC.close(write_fd)
      end
    end
  end

  describe "#stop" do
    it "sets running to false" do
      read_fd, write_fd = create_pipe
      begin
        reader = Termisu::Reader.new(read_fd)
        parser = Termisu::Input::Parser.new(reader)
        source = Termisu::Event::Source::Input.new(reader, parser)
        channel = Channel(Termisu::Event::Any).new(10)

        source.start(channel)
        source.running?.should be_true

        source.stop
        source.running?.should be_false

        channel.close
      ensure
        reader.try(&.close)
        LibC.close(read_fd)
        LibC.close(write_fd)
      end
    end

    it "is idempotent (can be called multiple times)" do
      read_fd, write_fd = create_pipe
      begin
        reader = Termisu::Reader.new(read_fd)
        parser = Termisu::Input::Parser.new(reader)
        source = Termisu::Event::Source::Input.new(reader, parser)
        channel = Channel(Termisu::Event::Any).new(10)

        source.start(channel)
        source.stop
        source.stop # Second stop should not raise
        source.running?.should be_false

        channel.close
      ensure
        reader.try(&.close)
        LibC.close(read_fd)
        LibC.close(write_fd)
      end
    end

    it "can be called when not started" do
      read_fd, write_fd = create_pipe
      begin
        reader = Termisu::Reader.new(read_fd)
        parser = Termisu::Input::Parser.new(reader)
        source = Termisu::Event::Source::Input.new(reader, parser)

        # Should not raise
        source.stop
        source.running?.should be_false
      ensure
        reader.try(&.close)
        LibC.close(read_fd)
        LibC.close(write_fd)
      end
    end
  end

  describe "#running?" do
    it "returns false before start" do
      read_fd, write_fd = create_pipe
      begin
        reader = Termisu::Reader.new(read_fd)
        parser = Termisu::Input::Parser.new(reader)
        source = Termisu::Event::Source::Input.new(reader, parser)

        source.running?.should be_false
      ensure
        reader.try(&.close)
        LibC.close(read_fd)
        LibC.close(write_fd)
      end
    end

    it "returns true after start" do
      read_fd, write_fd = create_pipe
      begin
        reader = Termisu::Reader.new(read_fd)
        parser = Termisu::Input::Parser.new(reader)
        source = Termisu::Event::Source::Input.new(reader, parser)
        channel = Channel(Termisu::Event::Any).new(10)

        source.start(channel)
        source.running?.should be_true

        source.stop
        channel.close
      ensure
        reader.try(&.close)
        LibC.close(read_fd)
        LibC.close(write_fd)
      end
    end

    it "returns false after stop" do
      read_fd, write_fd = create_pipe
      begin
        reader = Termisu::Reader.new(read_fd)
        parser = Termisu::Input::Parser.new(reader)
        source = Termisu::Event::Source::Input.new(reader, parser)
        channel = Channel(Termisu::Event::Any).new(10)

        source.start(channel)
        source.stop
        source.running?.should be_false

        channel.close
      ensure
        reader.try(&.close)
        LibC.close(read_fd)
        LibC.close(write_fd)
      end
    end
  end

  describe "event routing" do
    it "sends Key events to channel" do
      read_fd, write_fd = create_pipe
      begin
        reader = Termisu::Reader.new(read_fd)
        parser = Termisu::Input::Parser.new(reader)
        source = Termisu::Event::Source::Input.new(reader, parser)
        channel = Channel(Termisu::Event::Any).new(10)

        source.start(channel)

        # Write 'a' to the pipe
        bytes = Bytes['a'.ord.to_u8]
        LibC.write(write_fd, bytes, bytes.size)

        # Wait for event with timeout
        select
        when event = channel.receive
          event.should be_a(Termisu::Event::Key)
          event.as(Termisu::Event::Key).key.should eq(Termisu::Input::Key::LowerA)
        when timeout(100.milliseconds)
          fail "Timeout waiting for key event"
        end

        source.stop
        channel.close
      ensure
        reader.try(&.close)
        LibC.close(read_fd)
        LibC.close(write_fd)
      end
    end

    it "sends multiple events in order" do
      read_fd, write_fd = create_pipe
      begin
        reader = Termisu::Reader.new(read_fd)
        parser = Termisu::Input::Parser.new(reader)
        source = Termisu::Event::Source::Input.new(reader, parser)
        channel = Channel(Termisu::Event::Any).new(10)

        source.start(channel)

        # Write 'ab' to the pipe
        bytes = Bytes['a'.ord.to_u8, 'b'.ord.to_u8]
        LibC.write(write_fd, bytes, bytes.size)

        # First event
        select
        when event = channel.receive
          key_event = event.as(Termisu::Event::Key)
          key_event.char.should eq('a')
        when timeout(100.milliseconds)
          fail "Timeout waiting for first key event"
        end

        # Second event
        select
        when event = channel.receive
          key_event = event.as(Termisu::Event::Key)
          key_event.char.should eq('b')
        when timeout(100.milliseconds)
          fail "Timeout waiting for second key event"
        end

        source.stop
        channel.close
      ensure
        reader.try(&.close)
        LibC.close(read_fd)
        LibC.close(write_fd)
      end
    end
  end

  describe "fragmented input" do
    {
      {"UTF-8", "\xE2\x82", "\xAC", Termisu::Input::Key::Unknown, '€', false},
      {"CSI", "\e[", "A", Termisu::Input::Key::Up, nil, false},
      {"Alt", "\e", "x", Termisu::Input::Key::LowerX, 'x', true},
      {"Alt UTF-8", "\e\xC3", "\xA9", Termisu::Input::Key::Unknown, 'é', true},
      {"paste start", "\e[20", "0~", Termisu::Input::Key::PasteStart, nil, false},
    }.each do |name, prefix, suffix, key, char, alt|
      it "preserves #{name} across readiness notifications" do
        read_fd, write_fd = create_pipe
        begin
          reader = Termisu::Reader.new(read_fd, 1)
          parser = RetainedFragmentParser.new(reader)
          source = Termisu::Event::Source::Input.new(reader, parser)
          channel = Channel(Termisu::Event::Any).new(10)
          source.start(channel)
          input = "q#{prefix}"
          LibC.write(write_fd, input.to_unsafe, input.bytesize)
          receive_input_key(channel).char.should eq('q')
          parser.wait_for_fragment
          select
          when event = channel.receive
            fail "fragment emitted #{event} before the suffix arrived"
          when timeout(10.milliseconds)
          end
          reader.available?.should be_false
          LibC.write(write_fd, suffix.to_unsafe, suffix.bytesize)
          event = receive_input_key(channel)
          event.key.should eq(key)
          event.char.should eq(char)
          event.alt?.should eq(alt)
        ensure
          source.try(&.stop)
          reader.try(&.close)
          LibC.close(read_fd)
          LibC.close(write_fd)
        end
      end
    end

    it "resolves a lone Escape without more input and keeps it event-owned across stop" do
      read_fd, write_fd = create_pipe
      begin
        reader = Termisu::Reader.new(read_fd)
        parser = RetainedFragmentParser.new(reader)
        source = Termisu::Event::Source::Input.new(reader, parser)
        channel = Channel(Termisu::Event::Any).new(1)
        source.start(channel)
        LibC.write(write_fd, "q\e".to_unsafe, 2)
        receive_input_key(channel).char.should eq('q')
        parser.wait_for_fragment
        source.stop
        source.prepare_raw_handoff.should be_false
        started = monotonic_now
        parser.resume_timeout
        source.start(channel)
        receive_input_key(channel).key.should eq(Termisu::Input::Key::Escape)
        (monotonic_now - started).should be >= 40.milliseconds
        source.stop
        source.prepare_raw_handoff.should be_true
      ensure
        source.try(&.stop)
        reader.try(&.close)
        LibC.close(read_fd)
        LibC.close(write_fd)
      end
    end

    it "flushes a truncated UTF-8 character at EOF without another notification" do
      read_fd, write_fd = create_pipe
      begin
        reader = Termisu::Reader.new(read_fd)
        parser = Termisu::Input::Parser.new(reader)
        source = Termisu::Event::Source::Input.new(reader, parser)
        channel = Channel(Termisu::Event::Any).new(1)
        LibC.write(write_fd, "\xE2\x82".to_unsafe, 2)
        LibC.close(write_fd)
        write_fd = -1
        source.start(channel)
        receive_input_key(channel).key.should eq(Termisu::Input::Key::Unknown)
        source.stop
        source.prepare_raw_handoff.should be_true
      ensure
        source.try(&.stop)
        reader.try(&.close)
        LibC.close(read_fd)
        LibC.close(write_fd) if write_fd >= 0
      end
    end
  end

  describe "bracketed paste boundaries" do
    paste_start = "\e[200~"
    paste_end = "\e[201~"

    it "delivers a complete bracketed paste through the zero-timeout poll loop" do
      read_fd, write_fd = create_pipe
      begin
        reader = Termisu::Reader.new(read_fd)
        parser = Termisu::Input::Parser.new(reader)
        source = Termisu::Event::Source::Input.new(reader, parser)
        channel = Channel(Termisu::Event::Any).new(10)
        source.start(channel)

        input = "#{paste_start}x#{paste_end}"
        LibC.write(write_fd, input.to_unsafe, input.bytesize)

        receive_input_key(channel).key.should eq(Termisu::Input::Key::PasteStart)
        receive_input_key(channel).key.should eq(Termisu::Input::Key::LowerX)
        receive_input_key(channel).key.should eq(Termisu::Input::Key::PasteEnd)

        source.stop
        channel.close
      ensure
        source.try(&.stop)
        reader.try(&.close)
        LibC.close(read_fd)
        LibC.close(write_fd)
      end
    end

    (1...paste_end.bytesize).each do |split|
      it "preserves an end marker fragmented after byte #{split}" do
        read_fd, write_fd = create_pipe
        begin
          reader = Termisu::Reader.new(read_fd)
          parser = Termisu::Input::Parser.new(reader)
          source = Termisu::Event::Source::Input.new(reader, parser)
          channel = Channel(Termisu::Event::Any).new(10)
          source.start(channel)

          input = "#{paste_start}x"
          LibC.write(write_fd, input.to_unsafe, input.bytesize)
          receive_input_key(channel).key.should eq(Termisu::Input::Key::PasteStart)
          receive_input_key(channel).key.should eq(Termisu::Input::Key::LowerX)

          prefix = paste_end.byte_slice(0, split)
          LibC.write(write_fd, prefix.to_unsafe, prefix.bytesize)
          select
          when event = channel.receive
            fail "fragment emitted #{event} before the end marker was complete"
          when timeout(20.milliseconds)
          end

          suffix = paste_end.byte_slice(split)
          LibC.write(write_fd, suffix.to_unsafe, suffix.bytesize)
          receive_input_key(channel).key.should eq(Termisu::Input::Key::PasteEnd)

          source.stop
          channel.close
        ensure
          source.try(&.stop)
          reader.try(&.close)
          LibC.close(read_fd)
          LibC.close(write_fd)
        end
      end
    end

    it "wakes for a parser-owned paste deadline without more input" do
      read_fd, write_fd = create_pipe
      begin
        reader = Termisu::Reader.new(read_fd)
        parser = Termisu::Input::Parser.new(reader)
        source = Termisu::Event::Source::Input.new(reader, parser)
        channel = Channel(Termisu::Event::Any).new(2)
        source.start(channel)

        input = "#{paste_start}\e"
        LibC.write(write_fd, input.to_unsafe, input.bytesize)
        receive_input_key(channel).key.should eq(Termisu::Input::Key::PasteStart)
        receive_input_key(channel, 1500.milliseconds).key.should eq(Termisu::Input::Key::Escape)

        source.stop
        channel.close
      ensure
        source.try(&.stop)
        reader.try(&.close)
        LibC.close(read_fd)
        LibC.close(write_fd)
      end
    end

    it "does not let a pasted escape consume the closing marker" do
      read_fd, write_fd = create_pipe
      begin
        reader = Termisu::Reader.new(read_fd)
        parser = Termisu::Input::Parser.new(reader)
        source = Termisu::Event::Source::Input.new(reader, parser)
        channel = Channel(Termisu::Event::Any).new(10)
        source.start(channel)

        input = "#{paste_start}x\e#{paste_end}"
        LibC.write(write_fd, input.to_unsafe, input.bytesize)

        receive_input_key(channel).key.should eq(Termisu::Input::Key::PasteStart)
        receive_input_key(channel).key.should eq(Termisu::Input::Key::LowerX)
        receive_input_key(channel).key.should eq(Termisu::Input::Key::Escape)
        receive_input_key(channel).key.should eq(Termisu::Input::Key::PasteEnd)

        source.stop
        channel.close
      ensure
        source.try(&.stop)
        reader.try(&.close)
        LibC.close(read_fd)
        LibC.close(write_fd)
      end
    end
  end

  describe "restart lifecycle" do
    it "releases every idle run before restarting" do
      read_fd, write_fd = create_pipe
      begin
        reader = Termisu::Reader.new(read_fd)
        source = Termisu::Event::Source::Input.new(reader, Termisu::Input::Parser.new(reader))
        channel = Channel(Termisu::Event::Any).new(1)

        16.times do
          source.start(channel)
          descriptors = input_readiness_descriptors(source)

          source.stop
          source.stop_required?.should be_false
          descriptors.each do |descriptor|
            result = LibC.fcntl(descriptor, LibC::F_GETFD, 0)
            error = Errno.value
            result.should eq(-1)
            error.should eq(Errno::EBADF)
          end
          LibC.fcntl(read_fd, LibC::F_GETFD, 0).should_not eq(-1)
        end
      ensure
        source.try(&.stop)
        channel.try(&.close)
        reader.try(&.close)
        LibC.close(read_fd)
        LibC.close(write_fd)
      end
    end

    {% if Fiber.has_constant?(:ExecutionContext) %}
      it "keeps resources until worker cleanup finishes during concurrent stops" do
        read_fd, write_fd = create_pipe
        entered = Channel(Nil).new(1)
        release = Channel(Nil).new
        attempting = Channel(Nil).new(2)
        stopped = Channel(Exception?).new(2)
        begin
          reader = Termisu::Reader.new(read_fd)
          source = Termisu::Event::Source::Input.new(reader, Termisu::Input::Parser.new(reader))
          channel = Channel(Termisu::Event::Any).new(1)
          source.start(channel)
          lease = source.@lease || fail "input readiness lease not created"
          descriptors = input_readiness_descriptors(source)
          lease.delay_cleanup_for_spec(entered, release)

          2.times do
            spawn do
              attempting.send(nil)
              error = begin
                source.stop
                nil
              rescue ex
                ex
              end
              stopped.send(error)
            end
          end
          2.times do
            select
            when attempting.receive
            when timeout(1.second)
              fail "Stop did not start"
            end
          end
          select
          when entered.receive
          when timeout(1.second)
            fail "Worker did not enter cleanup"
          end

          select
          when stopped.receive
            fail "Stop returned before worker cleanup finished"
          else
          end
          descriptors.each do |descriptor|
            LibC.fcntl(descriptor, LibC::F_GETFD, 0).should_not eq(-1)
          end

          release.close
          2.times do
            select
            when error = stopped.receive
              error.should be_nil
            when timeout(1.second)
              fail "Stop did not finish after worker cleanup"
            end
          end
          source.stop_required?.should be_false
          descriptors.each do |descriptor|
            result = LibC.fcntl(descriptor, LibC::F_GETFD, 0)
            error = Errno.value
            result.should eq(-1)
            error.should eq(Errno::EBADF)
          end
          LibC.fcntl(read_fd, LibC::F_GETFD, 0).should_not eq(-1)
        ensure
          release.close unless release.closed?
          source.try(&.stop)
          channel.try(&.close)
          reader.try(&.close)
          LibC.close(read_fd)
          LibC.close(write_fd)
        end
      end
    {% end %}

    it "can be started again after stopping" do
      read_fd, write_fd = create_pipe
      begin
        reader = Termisu::Reader.new(read_fd)
        parser = Termisu::Input::Parser.new(reader)
        source = Termisu::Event::Source::Input.new(reader, parser)
        channel = Channel(Termisu::Event::Any).new(10)

        # First start/stop cycle
        source.start(channel)
        source.running?.should be_true
        first_fiber = source.@fiber || fail "input fiber not started"
        source.stop
        source.running?.should be_false
        200.times do
          break if first_fiber.dead?
          sleep 1.millisecond
        end
        first_fiber.dead?.should be_true

        # Second start should work with new channel
        channel2 = Channel(Termisu::Event::Any).new(10)
        source.start(channel2)
        source.running?.should be_true

        # Verify it still processes input after restart
        bytes = Bytes['x'.ord.to_u8]
        LibC.write(write_fd, bytes, bytes.size)

        select
        when event = channel2.receive
          event.should be_a(Termisu::Event::Key)
          event.as(Termisu::Event::Key).char.should eq('x')
        when timeout(100.milliseconds)
          fail "Timeout waiting for key event after restart"
        end

        source.stop
        channel.close
        channel2.close
      ensure
        reader.try(&.close)
        LibC.close(read_fd)
        LibC.close(write_fd)
      end
    end

    it "clears protocol de-duplication state before raw input takes ownership" do
      read_fd, write_fd = create_pipe
      begin
        reader = Termisu::Reader.new(read_fd)
        parser = Termisu::Input::Parser.new(reader)
        source = Termisu::Event::Source::Input.new(reader, parser)
        channel = Channel(Termisu::Event::Any).new(1)

        source.start(channel)
        protocol_event = "\e[120;1;120u".to_slice
        LibC.write(write_fd, protocol_event, protocol_event.size)

        select
        when event = channel.receive
          event.as(Termisu::Event::Key).char.should eq('x')
        when timeout(100.milliseconds)
          fail "Kitty protocol event was not delivered"
        end

        source.stop
        source.prepare_raw_handoff.should be_true

        LibC.write(write_fd, "x".to_unsafe, 1)
        reader.read_byte(100).should eq('x'.ord.to_u8)

        resumed_channel = Channel(Termisu::Event::Any).new(1)
        source.start(resumed_channel)
        LibC.write(write_fd, "x".to_unsafe, 1)

        select
        when event = resumed_channel.receive
          key_event = event.as(Termisu::Event::Key)
          key_event.key.should eq(Termisu::Input::Key::LowerX)
          key_event.char.should eq('x')
        when timeout(100.milliseconds)
          fail "genuine key after raw handoff was not delivered"
        end

        source.stop
        channel.close
        resumed_channel.close
      ensure
        reader.try(&.close)
        LibC.close(read_fd)
        LibC.close(write_fd)
      end
    end

    it "preserves order across a slow consumer and stops without draining a full channel" do
      read_fd, write_fd = create_pipe
      output = Channel(Termisu::Event::Any).new(1)
      begin
        reader = Termisu::Reader.new(read_fd)
        parser = ObservedInputParser.new(reader)
        source = Termisu::Event::Source::Input.new(reader, parser)
        source.start(output)
        LibC.write(write_fd, "abcd".to_unsafe, 4).should eq(4)

        # Release one slot only after the next key has been parsed.
        receive_input_key(parser.parsed).char.should eq('a')
        receive_input_key(parser.parsed).char.should eq('b')
        receive_input_key(output).char.should eq('a')
        receive_input_key(parser.parsed).char.should eq('c')

        stopped = Channel(Nil).new(1)
        spawn do
          source.stop
          stopped.send(nil)
        end
        select
        when stopped.receive
        when timeout(500.milliseconds)
          fail "Input.stop waited for the consumer to drain the full channel"
        end

        source.prepare_raw_handoff.should be_false
        receive_input_key(output).char.should eq('b')
        source.start(output)
        receive_input_key(output).char.should eq('c')
        receive_input_key(output).char.should eq('d')
      ensure
        output.close
        source.try(&.stop)
        reader.try(&.close)
        LibC.close(read_fd)
        LibC.close(write_fd)
      end
    end

    it "keeps an event blocked by backpressure for the restarted fiber" do
      read_fd, write_fd = create_pipe
      begin
        reader = Termisu::Reader.new(read_fd)
        parser = ObservedInputParser.new(reader)
        source = Termisu::Event::Source::Input.new(reader, parser)
        blocked_channel = Channel(Termisu::Event::Any).new

        source.start(blocked_channel)
        LibC.write(write_fd, "x".to_unsafe, 1)
        receive_input_key(parser.parsed).char.should eq('x')

        fiber = source.@fiber || fail "input fiber not started"
        source.stop
        source.running?.should be_false
        source.prepare_raw_handoff.should be_false
        200.times do
          break if fiber.dead?
          sleep 1.millisecond
        end
        fiber.dead?.should be_true

        resumed_channel = Channel(Termisu::Event::Any).new(1)
        source.start(resumed_channel)

        select
        when event = resumed_channel.receive
          event.as(Termisu::Event::Key).char.should eq('x')
        when timeout(100.milliseconds)
          fail "parsed input was lost while handing off ownership"
        end

        source.stop
        source.prepare_raw_handoff.should be_true
        blocked_channel.close
        resumed_channel.close
      ensure
        reader.try(&.close)
        LibC.close(read_fd)
        LibC.close(write_fd)
      end
    end

    it "rejects a raw handoff while a paste-end probe retains bytes" do
      read_fd, write_fd = create_pipe
      begin
        reader = Termisu::Reader.new(read_fd)
        parser = Termisu::Input::Parser.new(reader)
        source = Termisu::Event::Source::Input.new(reader, parser)
        channel = Channel(Termisu::Event::Any).new(2)

        source.start(channel)
        LibC.write(write_fd, "\e[200~\e".to_unsafe, 7)

        select
        when event = channel.receive
          event.as(Termisu::Event::Key).key.should eq(Termisu::Input::Key::PasteStart)
        when timeout(100.milliseconds)
          fail "paste start was not parsed"
        end
        sleep 20.milliseconds # let the parser retain the marker's lone ESC

        source.stop
        source.prepare_raw_handoff.should be_false

        LibC.write(write_fd, "[201~X".to_unsafe, 6)
        retained = parser.poll_event(100)
        retained.as(Termisu::Event::Key).key.should eq(Termisu::Input::Key::PasteEnd)
        source.prepare_raw_handoff.should be_true

        source.start(channel)
        select
        when event = channel.receive
          event.as(Termisu::Event::Key).char.should eq('X')
        when timeout(100.milliseconds)
          fail "input after the retained probe was not parsed"
        end

        source.stop
        source.prepare_raw_handoff.should be_true
        channel.close
      ensure
        reader.try(&.close)
        LibC.close(read_fd)
        LibC.close(write_fd)
      end
    end
  end

  describe "Channel::ClosedError handling" do
    it "handles closed channel gracefully" do
      read_fd, write_fd = create_pipe
      begin
        reader = Termisu::Reader.new(read_fd)
        parser = Termisu::Input::Parser.new(reader)
        source = Termisu::Event::Source::Input.new(reader, parser)
        channel = Channel(Termisu::Event::Any).new(1)

        source.start(channel)
        Fiber.yield # Let fiber start

        # Write data and close channel while source is running
        bytes = Bytes['a'.ord.to_u8]
        LibC.write(write_fd, bytes, bytes.size)

        # Wait for event to be received before closing
        select
        when channel.receive
          # Event received
        when timeout(100.milliseconds)
          # Timeout is ok, we just want to ensure fiber processed input
        end

        channel.close
        source.stop

        # Should have stopped without raising
        source.running?.should be_false
      ensure
        reader.try(&.close)
        LibC.close(read_fd)
        LibC.close(write_fd)
      end
    end
  end

  describe "thread safety" do
    it "uses Atomic for running state" do
      read_fd, write_fd = create_pipe
      begin
        reader = Termisu::Reader.new(read_fd)
        parser = Termisu::Input::Parser.new(reader)
        source = Termisu::Event::Source::Input.new(reader, parser)
        channel = Channel(Termisu::Event::Any).new(10)
        started = Channel(Nil).new
        stopped = Channel(Nil).new

        # Start and stop from different contexts should be safe
        spawn do
          source.start(channel)
          started.send(nil)
          stopped.receive # Wait for signal to stop
          source.stop
        end

        # Wait for start confirmation
        started.receive
        source.running?.should be_true

        # Signal stop and verify
        stopped.send(nil)
        Fiber.yield
        sleep 5.milliseconds # Brief yield for stop to complete
        source.running?.should be_false

        channel.close
      ensure
        reader.try(&.close)
        LibC.close(read_fd)
        LibC.close(write_fd)
      end
    end
  end
end

describe Termisu::Event::Source::Input do
  describe "cooperative readiness" do
    it "retries a nonblocking control read after EAGAIN" do
      read_fd, write_fd = create_pipe
      begin
        Termisu::Event::Source::Input.control_retry_for_spec(read_fd).should be_true
      ensure
        LibC.close(read_fd)
        LibC.close(write_fd)
      end
    end

    it "cancels despite a full nonblocking control pipe" do
      read_fd, write_fd = create_pipe
      begin
        Termisu::Event::Source::Input.saturated_cancel_for_spec(read_fd).should be_true
      ensure
        LibC.close(read_fd)
        LibC.close(write_fd)
      end
    end

    it "preserves worker failure behind a full nonblocking wake pipe" do
      read_fd, write_fd = create_pipe
      begin
        reader = InputReadinessCountingReader.new(read_fd)
        parser = Termisu::Input::Parser.new(reader)
        source = Termisu::Event::Source::Input.new(reader, parser)
        channel = Channel(Termisu::Event::Any).new(1)
        source.start(channel)
        descriptors = input_readiness_descriptors(source)
        source.saturate_readiness_wake_for_spec
        source.fail_readiness_poll_for_spec
        source.await_readiness_backpressure_for_spec
        done = source.@done || fail "input completion channel not created"
        select
        when done.receive?
        when timeout(1.second)
          fail "Input did not finish after a backpressured worker failure"
        end
        error = expect_raises(Termisu::IOError, "Input readiness poll() failed") { source.stop }
        error.errno.should eq(Errno::EFAULT)
        reader.wait_count.get.should eq(0)
        descriptors.each { |descriptor| LibC.fcntl(descriptor, LibC::F_GETFD, 0).should eq(-1) }
        LibC.fcntl(read_fd, LibC::F_GETFD, 0).should_not eq(-1)
      ensure
        source.try(&.stop)
        reader.try(&.close)
        channel.try(&.close)
        LibC.close(read_fd)
        LibC.close(write_fd)
      end
    end

    it "delivers appended regular-file input after EOF without spinning" do
      File.tempfile("termisu-input") do |file|
        file.print("a")
        file.flush
        file.rewind
        reader = InputReadinessCountingReader.new(file.fd)
        parser = Termisu::Input::Parser.new(reader)
        source = Termisu::Event::Source::Input.new(reader, parser)
        channel = Channel(Termisu::Event::Any).new(1)
        begin
          source.start(channel)
          receive_input_key(channel).char.should eq('a')
          deadline = monotonic_now + 1.second
          until reader.eof?
            fail "Input did not reach regular-file EOF" if monotonic_now >= deadline
            sleep 1.millisecond
          end
          before = reader.wait_count.get
          sleep 20.milliseconds
          (reader.wait_count.get - before).should be < 100
          File.open(file.path, "a", &.print("b"))
          receive_input_key(channel).char.should eq('b')
        ensure
          source.stop
          reader.close
          channel.close
        end
      end
    end

    it "does not directly probe the input descriptor while idle" do
      Termisu::Event::Source::Input::IDLE_SLEEP.should eq(4.milliseconds)
      read_fd, write_fd = create_pipe
      begin
        reader = InputReadinessCountingReader.new(read_fd)
        parser = Termisu::Input::Parser.new(reader)
        source = Termisu::Event::Source::Input.new(reader, parser)
        channel = Channel(Termisu::Event::Any).new(1)

        source.start(channel)
        100.times { Fiber.yield }
        reader.wait_count.get.should eq(0)

        LibC.write(write_fd, "a".to_unsafe, 1)
        receive_input_key(channel).char.should eq('a')

        source.stop
        channel.close
      ensure
        source.try(&.stop)
        reader.try(&.close)
        LibC.close(read_fd)
        LibC.close(write_fd)
      end
    end

    it "preserves descriptor flags throughout the readiness lease" do
      read_fd, write_fd = create_pipe
      begin
        before = LibC.fcntl(read_fd, LibC::F_GETFL, 0)
        reader = Termisu::Reader.new(read_fd)
        parser = Termisu::Input::Parser.new(reader)
        source = Termisu::Event::Source::Input.new(reader, parser)
        channel = Channel(Termisu::Event::Any).new(1)

        source.start(channel)
        LibC.fcntl(read_fd, LibC::F_GETFL, 0).should eq(before)
        source.stop
        LibC.fcntl(read_fd, LibC::F_GETFL, 0).should eq(before)

        channel.close
      ensure
        source.try(&.stop)
        reader.try(&.close)
        LibC.close(read_fd)
        LibC.close(write_fd)
      end
    end

    it "keeps output usable when input and output share an open description" do
      left, right = UNIXSocket.pair
      begin
        # Warm Crystal's socket wrapper before taking the baseline: on kqueue
        # platforms its first write enables nonblocking mode on the shared open
        # description. The readiness lease itself must make no further change.
        left.write("warmup".to_slice)
        warmup = Bytes.new(6)
        right.read_fully(warmup)
        before = LibC.fcntl(left.fd, LibC::F_GETFL, 0)
        reader = Termisu::Reader.new(left.fd)
        parser = Termisu::Input::Parser.new(reader)
        source = Termisu::Event::Source::Input.new(reader, parser)
        channel = Channel(Termisu::Event::Any).new(1)

        source.start(channel)
        left.write("output".to_slice)
        buffer = Bytes.new(6)
        right.read_fully(buffer)
        String.new(buffer).should eq("output")
        LibC.fcntl(left.fd, LibC::F_GETFL, 0).should eq(before)

        source.stop
        channel.close
      ensure
        source.try(&.stop)
        reader.try(&.close)
        left.close
        right.close
      end
    end

    it "propagates startup EIO without a hangup" do
      read_fd, write_fd = create_pipe
      begin
        reader = Termisu::Reader.new(read_fd)
        source = FailingStartupInput.new(reader, Termisu::Input::Parser.new(reader))
        source.start(Channel(Termisu::Event::Any).new(1))
        select
        when error = source.errors.receive
          error.errno.should eq(Errno::EIO)
        when timeout(500.milliseconds)
          fail "startup EIO was swallowed"
        end
      ensure
        source.try(&.stop)
        reader.try(&.close)
        LibC.close(read_fd)
        LibC.close(write_fd)
      end
    end

    {% if flag?(:linux) %}
      it "replays a retained paste probe once and parks after PTY hangup" do
        master = slave = -1
        Termisu::Testing::Pty::LibPty.openpty(pointerof(master), pointerof(slave), nil, nil, nil).should eq(0)
        begin
          reader = InputReadinessCountingReader.new(master)
          parser = RetainedFragmentParser.new(reader)
          source = Termisu::Event::Source::Input.new(reader, parser)
          channel = Channel(Termisu::Event::Any).new(5)
          source.start(channel)
          input = "\e[200~\e[20"
          LibC.write(slave, input.to_unsafe, input.bytesize).should eq(input.bytesize)
          receive_input_key(channel).key.should eq(Termisu::Input::Key::PasteStart)
          parser.wait_for_fragment
          source.stop
          parser.@paste_deadline.should_not be_nil
          parser.@pending.to_a.should eq("\e[20".to_slice.to_a)
          LibC.close(slave)
          slave = -1
          source.start(channel)
          "\e[20".each_char { |char| receive_input_key(channel).char.should eq(char) }
          parser.@paste_deadline.should be_nil
          parser.@fragment_deadline.should be_nil
          waits = reader.wait_count.get
          sleep 20.milliseconds
          reader.wait_count.get.should be <= waits + 1
          source.running?.should be_true
          started = monotonic_now
          source.stop
          (monotonic_now - started).should be < 500.milliseconds
          source.stop_required?.should be_false
          channel.close
          channel.receive?.should be_nil
        ensure
          source.try(&.stop)
          reader.try(&.close)
          LibC.close(master)
          LibC.close(slave) if slave >= 0
        end
      end

      it "replays retained Escape once and parks when a PTY hangs up before restart" do
        master = slave = -1
        Termisu::Testing::Pty::LibPty.openpty(pointerof(master), pointerof(slave), nil, nil, nil).should eq(0)
        begin
          reader = InputReadinessCountingReader.new(master)
          parser = RetainedFragmentParser.new(reader)
          source = Termisu::Event::Source::Input.new(reader, parser)
          channel = Channel(Termisu::Event::Any).new(2)
          source.start(channel)
          LibC.write(slave, "q\e".to_unsafe, 2).should eq(2)
          receive_input_key(channel).char.should eq('q')
          parser.wait_for_fragment
          source.stop
          source.prepare_raw_handoff.should be_false
          LibC.close(slave)
          slave = -1
          source.start(channel)
          receive_input_key(channel).key.should eq(Termisu::Input::Key::Escape)
          waits = reader.wait_count.get
          # The worker may still publish its one HUP after deadline replay.
          sleep 20.milliseconds
          reader.wait_count.get.should be <= waits + 1
          source.running?.should be_true
          started = monotonic_now
          source.stop
          (monotonic_now - started).should be < 500.milliseconds
          source.stop_required?.should be_false
          channel.close
          channel.receive?.should be_nil
        ensure
          source.try(&.stop)
          reader.try(&.close)
          LibC.close(master)
          LibC.close(slave) if slave >= 0
        end
      end
    {% end %}

    it "delivers trailing bytes in order and parks after HUP" do
      read_fd, write_fd = create_pipe
      begin
        reader = InputReadinessCountingReader.new(read_fd)
        parser = Termisu::Input::Parser.new(reader)
        source = InputReadinessParkingSource.new(reader, parser)
        channel = Channel(Termisu::Event::Any).new(3)

        source.start(channel)
        LibC.write(write_fd, "aé".to_unsafe, "aé".bytesize)
        LibC.close(write_fd)
        write_fd = -1

        receive_input_key(channel).char.should eq('a')
        receive_input_key(channel).char.should eq('é')
        # EOF can precede the final HUP notification; wait for its drain to finish.
        select
        when source.parked.receive
        when timeout(500.milliseconds)
          fail "input source did not park after HUP"
        end
        reader.@eof.should be_true
        count_at_eof = reader.wait_count.get
        100.times { Fiber.yield }
        reader.wait_count.get.should eq(count_at_eof)

        source.stop
        channel.close
      ensure
        source.try(&.stop)
        reader.try(&.close)
        LibC.close(read_fd)
        LibC.close(write_fd) if write_fd >= 0
      end
    end

    it "reaps a finished readiness lease when removed from a running loop" do
      read_fd, write_fd = create_pipe
      reader = Termisu::Reader.new(read_fd)
      parser = Termisu::Input::Parser.new(reader)
      source = Termisu::Event::Source::Input.new(reader, parser)
      event_loop = Termisu::Event::Loop.new

      begin
        source.stop_required?.should be_false
        event_loop.add_source(source).start
        source.stop_required?.should be_true

        descriptors = input_readiness_descriptors(source)
        done = source.@done || fail "input completion signal not created"
        event_loop.output.close
        LibC.write(write_fd, "x".to_unsafe, 1).should eq(1)

        select
        when done.receive?
        when timeout(500.milliseconds)
          fail "input source did not finish after its output closed"
        end

        source.running?.should be_false
        source.stop_required?.should be_true
        event_loop.remove_source(source)
        source.stop_required?.should be_false
        descriptors.each do |descriptor|
          LibC.fcntl(descriptor, LibC::F_GETFD, 0).should eq(-1)
        end
        LibC.fcntl(read_fd, LibC::F_GETFD, 0).should_not eq(-1)
      ensure
        source.stop
        event_loop.stop
        reader.close
        LibC.close(read_fd)
        LibC.close(write_fd)
      end
    end

    it "reports the original polling error on removal and restarts cleanly" do
      read_fd, write_fd = create_pipe
      reader = Termisu::Reader.new(read_fd)
      parser = Termisu::Input::Parser.new(reader)
      source = Termisu::Event::Source::Input.new(reader, parser)
      event_loop = Termisu::Event::Loop.new

      begin
        event_loop.add_source(source).start
        descriptors = input_readiness_descriptors(source)
        done = source.@done || fail "input completion signal not created"
        source.fail_readiness_poll_for_spec

        select
        when done.receive?
        when timeout(1.second)
          fail "input source did not finish after its poll failed"
        end

        error = expect_raises(Termisu::IOError, "Input readiness poll() failed") do
          event_loop.remove_source(source)
        end
        error.errno.should eq(Errno::EFAULT)
        source.stop_required?.should be_false
        event_loop.source_names.should_not contain("input")
        descriptors.each do |descriptor|
          LibC.fcntl(descriptor, LibC::F_GETFD, 0).should eq(-1)
        end
        LibC.fcntl(read_fd, LibC::F_GETFD, 0).should_not eq(-1)
        source.stop

        restarted_output = Channel(Termisu::Event::Any).new(1)
        source.start(restarted_output)
        LibC.write(write_fd, "x".to_unsafe, 1).should eq(1)
        receive_input_key(restarted_output).char.should eq('x')
        source.stop
      ensure
        source.stop
        event_loop.stop
        restarted_output.try(&.close)
        reader.close
        LibC.close(read_fd)
        LibC.close(write_fd)
      end
    end

    it "distinguishes invalid descriptors from poll errors and preserves HUP tails" do
      invalid = expect_raises(Termisu::IOError, "POLLNVAL") do
        Termisu::Event::Source::Input.readiness_status_for_spec(Termisu::System::Poll::POLLNVAL)
      end
      invalid.errno.should eq(Errno::EBADF)

      poll_error = Termisu::System::Poll::POLLERR
      error = expect_raises(IO::Error, "POLLERR") do
        Termisu::Event::Source::Input.readiness_status_for_spec(poll_error)
      end
      error.message.should eq("Input readiness poll() reported POLLERR (revents=#{poll_error})")

      flags = poll_error | Termisu::System::Poll::POLLIN | Termisu::System::Poll::POLLHUP
      status = Termisu::Event::Source::Input.readiness_status_for_spec(flags)
      status.hangup?.should be_true
    end

    it "closes every descriptor when the worker join re-raises" do
      read_fd, write_fd = create_pipe
      begin
        descriptors, error = Termisu::Event::Source::Input.worker_failure_cleanup_for_spec(read_fd)

        error.should be_a(ArgumentError)
        error.try(&.message).should eq("readiness worker fault")
        descriptors.each do |descriptor|
          LibC.fcntl(descriptor, LibC::F_GETFD, 0).should eq(-1)
        end
      ensure
        LibC.close(read_fd)
        LibC.close(write_fd)
      end
    end

    it "fairly drains a HUP tail larger than one reader buffer" do
      read_fd, write_fd = create_pipe
      begin
        reader = Termisu::Reader.new(read_fd)
        parser = Termisu::Input::Parser.new(reader)
        source = Termisu::Event::Source::Input.new(reader, parser)
        input = String.build do |io|
          193.times { |index| io << ('a'.ord + index % 26).chr }
        end
        channel = Channel(Termisu::Event::Any).new(input.bytesize)

        source.start(channel)
        LibC.write(write_fd, input.to_unsafe, input.bytesize).should eq(input.bytesize)
        LibC.close(write_fd)
        write_fd = -1

        output = String.build do |io|
          input.bytesize.times { io << receive_input_key(channel).char }
        end
        output.should eq(input)
        reader.@eof.should be_true

        source.stop
        channel.close
      ensure
        source.try(&.stop)
        reader.try(&.close)
        LibC.close(read_fd)
        LibC.close(write_fd) if write_fd >= 0
      end
    end

    it "releases every readiness descriptor over repeated restarts" do
      read_fd, write_fd = create_pipe
      begin
        reader = Termisu::Reader.new(read_fd)
        parser = Termisu::Input::Parser.new(reader)
        source = Termisu::Event::Source::Input.new(reader, parser)
        channel = Channel(Termisu::Event::Any).new(1)

        32.times do
          source.start(channel)
          descriptors = input_readiness_descriptors(source)
          source.stop
          descriptors.each do |descriptor|
            LibC.fcntl(descriptor, LibC::F_GETFD, 0).should eq(-1)
          end
        end

        channel.close
      ensure
        source.try(&.stop)
        reader.try(&.close)
        LibC.close(read_fd)
        LibC.close(write_fd)
      end
    end

    it "delivers input that arrives after an idle stretch" do
      read_fd, write_fd = create_pipe
      begin
        reader = Termisu::Reader.new(read_fd)
        parser = Termisu::Input::Parser.new(reader)
        source = Termisu::Event::Source::Input.new(reader, parser)
        channel = Channel(Termisu::Event::Any).new(10)

        source.start(channel)
        sleep 30.milliseconds # settle into the idle loop

        LibC.write(write_fd, "a".to_unsafe, 1)

        select
        when event = channel.receive
          event.should be_a(Termisu::Event::Key)
        when timeout(200.milliseconds)
          fail "input was not delivered after an idle stretch"
        end

        source.stop
        channel.close
      ensure
        reader.try(&.close)
        LibC.close(read_fd)
        LibC.close(write_fd)
      end
    end

    it "stops promptly from the idle loop" do
      read_fd, write_fd = create_pipe
      begin
        reader = Termisu::Reader.new(read_fd)
        parser = Termisu::Input::Parser.new(reader)
        source = Termisu::Event::Source::Input.new(reader, parser)
        channel = Channel(Termisu::Event::Any).new(10)

        source.start(channel)
        sleep 20.milliseconds # ensure the fiber is parked in the idle sleep

        fiber = source.@fiber || fail "input fiber not started"
        elapsed = Time.measure do
          source.stop
          # Await actual loop termination, not just the cleared flag: a
          # stalled fiber fails the dead? assertion below after ~200ms.
          200.times do
            break if fiber.dead?
            sleep 1.millisecond
          end
        end

        fiber.dead?.should be_true
        source.running?.should be_false
        elapsed.should be < 200.milliseconds
        channel.close
      ensure
        reader.try(&.close)
        LibC.close(read_fd)
        LibC.close(write_fd)
      end
    end
  end
end
