require "../spec_helper"

private class RestoreFailureBackend < Termisu::Terminal::Backend
  def disable_raw_mode
    raise "termios restore failed"
  end
end

describe Termisu::Renderer do
  describe "abstract interface" do
    it "tracks method calls correctly" do
      renderer = MockRenderer.new

      renderer.write("hello")
      renderer.write("world")
      renderer.flush
      renderer.close

      renderer.write_calls.should eq(["hello", "world"])
      renderer.flush_count.should eq(1)
      renderer.close_count.should eq(1)
      renderer.size.should eq({80, 24})
    end
  end
end

describe Termisu::Terminal::Backend do
  describe ".new" do
    it "opens /dev/tty and provides valid file descriptors" do
      backend = Termisu::Terminal::Backend.new
      backend.infd.should be >= 0
      backend.outfd.should be >= 0
    ensure
      backend.try &.close
    end
  end

  describe "#write and #flush" do
    it "writes data and escape sequences to the terminal" do
      backend = Termisu::Terminal::Backend.new
      # Use invisible sequences to avoid polluting test output
      backend.write("\e7") # Save cursor
      backend.write("\e8") # Restore cursor
      backend.flush
    ensure
      backend.try &.close
    end
  end

  describe "#raw_mode?" do
    it "tracks raw mode state through enable/disable cycle" do
      backend = Termisu::Terminal::Backend.new

      backend.raw_mode?.should be_false

      backend.enable_raw_mode
      backend.raw_mode?.should be_true

      backend.disable_raw_mode
      backend.raw_mode?.should be_false
    ensure
      backend.try &.close
    end

    it "is idempotent for both enable and disable" do
      backend = Termisu::Terminal::Backend.new

      # Multiple enables should be idempotent
      backend.enable_raw_mode
      backend.enable_raw_mode
      backend.enable_raw_mode
      backend.raw_mode?.should be_true

      # Multiple disables should be idempotent
      backend.disable_raw_mode
      backend.disable_raw_mode
      backend.disable_raw_mode
      backend.raw_mode?.should be_false
    ensure
      backend.try &.close
    end
  end

  describe "#with_raw_mode" do
    it "enables raw mode only within block execution" do
      backend = Termisu::Terminal::Backend.new
      backend.raw_mode?.should be_false

      backend.with_raw_mode do
        backend.raw_mode?.should be_true
      end

      backend.raw_mode?.should be_false
    ensure
      backend.try &.close
    end

    it "restores state on exception and returns block result" do
      backend = Termisu::Terminal::Backend.new

      # Test exception handling
      expect_raises(Exception, "test") do
        backend.with_raw_mode { raise "test" }
      end
      backend.raw_mode?.should be_false

      # Test return value
      result = backend.with_raw_mode { 42 }
      result.should eq(42)
    ensure
      backend.try &.close
    end
  end

  describe "#size" do
    it "returns non-negative integer dimensions" do
      backend = Termisu::Terminal::Backend.new
      width, height = backend.size
      # unbuffer may return 0x0, real terminals return positive values
      width.should be >= 0
      height.should be >= 0
    ensure
      backend.try &.close
    end
  end

  describe "#close" do
    it "disables raw mode and can be called multiple times safely" do
      backend = Termisu::Terminal::Backend.new
      backend.enable_raw_mode
      backend.close
      backend.raw_mode?.should be_false

      # Multiple closes should be safe
      backend.close
      backend.close
    end

    {% unless flag?(:win32) %}
      it "restores the original tty attributes after password mode" do
        File.open("/dev/tty", "r+") do |tty|
          original = LibC::Termios.new
          LibC.tcgetattr(tty.fd, pointerof(original)).should eq(0)
          begin
            expected = original
            expected.c_lflag |= LibC::ECHO
            expected.c_lflag &= ~LibC::ICANON
            LibC.tcsetattr(tty.fd, LibC::TCSANOW, pointerof(expected)).should eq(0)

            backend = Termisu::Terminal::Backend.new
            backend.set_mode(Termisu::Terminal::Mode.password)
            actual = LibC::Termios.new
            LibC.tcgetattr(tty.fd, pointerof(actual)).should eq(0)
            (actual.c_lflag & LibC::ECHO).should eq(0)
            backend.close
            backend.close
            backend.current_mode.should be_nil
            LibC.tcgetattr(tty.fd, pointerof(actual)).should eq(0)
            actual.c_lflag.should eq(expected.c_lflag)
            actual.c_iflag.should eq(expected.c_iflag)
            actual.c_oflag.should eq(expected.c_oflag)
            actual.c_cflag.should eq(expected.c_cflag)
            actual.c_cc.should eq(expected.c_cc)
          ensure
            backend.try &.close
            LibC.tcsetattr(tty.fd, LibC::TCSANOW, pointerof(original)).should eq(0)
          end
        end
      end
    {% end %}

    it "closes descriptors when termios restoration fails and remains idempotent" do
      backend = RestoreFailureBackend.new

      expect_raises(Exception, "termios restore failed") { backend.close }
      expect_raises(IO::Error) { backend.write("closed") }

      backend.close
    end
  end

  # --- Terminal Mode API Tests ---

  describe "#current_mode" do
    it "returns nil before any mode is set" do
      backend = Termisu::Terminal::Backend.new
      backend.current_mode.should be_nil
    ensure
      backend.try &.close
    end

    it "returns the mode after set_mode is called" do
      backend = Termisu::Terminal::Backend.new
      backend.set_mode(Termisu::Terminal::Mode.raw)
      backend.current_mode.should eq(Termisu::Terminal::Mode.raw)
    ensure
      backend.try &.close
    end
  end

  describe "#set_mode" do
    it "sets raw mode and updates raw_mode? tracking" do
      backend = Termisu::Terminal::Backend.new
      backend.set_mode(Termisu::Terminal::Mode.raw)
      backend.current_mode.should eq(Termisu::Terminal::Mode.raw)
      backend.raw_mode?.should be_true
    ensure
      backend.try &.close
    end

    it "sets cooked mode and updates raw_mode? tracking" do
      backend = Termisu::Terminal::Backend.new
      backend.set_mode(Termisu::Terminal::Mode.cooked)
      backend.current_mode.should eq(Termisu::Terminal::Mode.cooked)
      backend.raw_mode?.should be_false
    ensure
      backend.try &.close
    end

    it "sets cbreak mode" do
      backend = Termisu::Terminal::Backend.new
      backend.set_mode(Termisu::Terminal::Mode.cbreak)
      backend.current_mode.should eq(Termisu::Terminal::Mode.cbreak)
      # cbreak has flags set
      backend.raw_mode?.should be_false
    ensure
      backend.try &.close
    end

    it "sets password mode" do
      backend = Termisu::Terminal::Backend.new
      backend.set_mode(Termisu::Terminal::Mode.password)
      backend.current_mode.should eq(Termisu::Terminal::Mode.password)
      backend.raw_mode?.should be_false
    ensure
      backend.try &.close
    end

    it "handles mode transitions" do
      backend = Termisu::Terminal::Backend.new

      backend.set_mode(Termisu::Terminal::Mode.raw)
      backend.raw_mode?.should be_true

      backend.set_mode(Termisu::Terminal::Mode.cooked)
      backend.raw_mode?.should be_false

      backend.set_mode(Termisu::Terminal::Mode.raw)
      backend.raw_mode?.should be_true
    ensure
      backend.try &.close
    end
  end

  describe "#with_mode" do
    it "sets mode within block and restores after" do
      backend = Termisu::Terminal::Backend.new
      backend.set_mode(Termisu::Terminal::Mode.raw)
      backend.raw_mode?.should be_true

      backend.with_mode(Termisu::Terminal::Mode.cooked) do
        backend.current_mode.should eq(Termisu::Terminal::Mode.cooked)
        backend.raw_mode?.should be_false
      end

      backend.current_mode.should eq(Termisu::Terminal::Mode.raw)
      backend.raw_mode?.should be_true
    ensure
      backend.try &.close
    end

    it "restores mode on exception" do
      backend = Termisu::Terminal::Backend.new
      backend.set_mode(Termisu::Terminal::Mode.raw)

      expect_raises(Exception, "test") do
        backend.with_mode(Termisu::Terminal::Mode.cooked) do
          backend.raw_mode?.should be_false
          raise "test"
        end
      end

      backend.current_mode.should eq(Termisu::Terminal::Mode.raw)
      backend.raw_mode?.should be_true
    ensure
      backend.try &.close
    end

    it "returns block result" do
      backend = Termisu::Terminal::Backend.new
      result = backend.with_mode(Termisu::Terminal::Mode.cooked) { 42 }
      result.should eq(42)
    ensure
      backend.try &.close
    end

    it "handles nested with_mode calls" do
      backend = Termisu::Terminal::Backend.new
      backend.set_mode(Termisu::Terminal::Mode.raw)

      backend.with_mode(Termisu::Terminal::Mode.cooked) do
        backend.current_mode.should eq(Termisu::Terminal::Mode.cooked)

        backend.with_mode(Termisu::Terminal::Mode.password) do
          backend.current_mode.should eq(Termisu::Terminal::Mode.password)
        end

        backend.current_mode.should eq(Termisu::Terminal::Mode.cooked)
      end

      backend.current_mode.should eq(Termisu::Terminal::Mode.raw)
    ensure
      backend.try &.close
    end

    it "defaults to raw mode when no previous mode was set" do
      backend = Termisu::Terminal::Backend.new
      backend.current_mode.should be_nil

      backend.with_mode(Termisu::Terminal::Mode.cooked) do
        backend.current_mode.should eq(Termisu::Terminal::Mode.cooked)
      end

      # Should restore to raw mode (default) since no previous mode
      backend.current_mode.should eq(Termisu::Terminal::Mode.raw)
    ensure
      backend.try &.close
    end
  end
end
