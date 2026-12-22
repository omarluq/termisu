require "spec"
require "../../../src/termisu"
require "../../../src/termisu/testing"
require "../../support/pty_release"

private class ReaderFailureTerminal < Termisu::Testing::Terminal
  def fail_reader : Nil
    @pty.master.close
  end
end

private def check_reader_completion(setup : String, diagnostic : String) : Nil
  PtyRelease.with_child(setup, 7) do |args, release|
    Termisu::Testing.terminal("sh", args) do |term|
      term.wait_until { term.reader_finished? } || fail term.diagnostics
      term.get_by_text("final").should be_true
      term.diagnostics.should contain(diagnostic)
      term.exited?.should be_false
      term.wait_for_exit(50.milliseconds).should be_nil

      release.print "go"
      release.flush
      status = term.wait_for_exit || fail term.diagnostics
      status.exit_signal?.should be_nil
      status.exit_code?.should eq(7)
      term.exited?.should be_true
      term.wait_for_exit(Time::Span.zero).try(&.exit_code?).should eq(7)
    end
  end
end

describe Termisu::Testing::Terminal do
  it "rejects nonpositive resize dimensions before changing the PTY or screen" do
    script = "stty -echo; printf ready; read -r line; printf '\\033[5;17H%s' \"$(stty size)\""
    Termisu::Testing.terminal("sh", ["-c", script], cols: 20, rows: 5) do |term|
      term.get_by_text("ready").should be_true
      [{0, 5}, {20, 0}, {-1, 5}, {20, -1}].each do |cols, rows|
        expect_raises(ArgumentError) { term.resize(cols, rows) }
      end
      {term.cols, term.rows}.should eq({20, 5})
      term.write("\n")
      term.locate("5 20").should eq({16, 4})
      term.find("ready").should eq({0, 0})
    end
  end

  it "tracks PTY growth and clips the screen and cursor on shrink" do
    script = <<-'SH'
      stty -echo
      printf 'ready'
      read -r line
      printf '\033[2;1H%s\033[8;30HX' "$(stty size)"
      read -r line
      printf '\033[3;1H%s' "$(stty size)"
      SH
    Termisu::Testing.terminal("sh", ["-c", script], cols: 20, rows: 5) do |term|
      term.get_by_text("ready").should be_true
      term.resize(30, 8)
      term.write("\n")
      term.locate("X").should eq({29, 7})
      term.find("8 30").should eq({0, 1})
      term.row(7).should eq(" " * 29 + "X")

      term.resize(20, 5)
      term.cursor.should eq({19, 4})
      term.find("X").should be_nil
      term.row(0).should eq("ready".ljust(20))
      term.write("\n")
      term.locate("5 20").should eq({0, 2})
    end
  end

  describe "#diagnostics" do
    it "captures a live child's screen without waiting for it to exit" do
      Termisu::Testing.terminal("sh", ["-c", "printf ready; exec sleep 5"]) do |term|
        term.get_by_text("ready").should be_true
        report = term.diagnostics
        report.should contain("child_terminated=false")
        report.should contain("reader_finished=false")
        report.should contain("reader_error=none")
        report.should contain("ready")
      end
    end

    it "preserves a PTY reader error alongside the last screen" do
      term = ReaderFailureTerminal.new("sh", ["-c", "printf ready; exec sleep 5"])
      begin
        term.get_by_text("ready").should be_true
        term.fail_reader
        term.wait_until { term.reader_finished? }.should be_true
        report = term.diagnostics
        report.should contain("reader_finished=true")
        report.should_not contain("reader_error=none")
        report.should contain("ready")
      ensure
        term.close
      end
    end

    it "preserves screen parser exceptions and marks the reader finished" do
      Termisu::Testing.terminal("sh", ["-c", "printf 'ready\\033[38;5;999m'; exec sleep 5"]) do |term|
        term.wait_until { term.reader_finished? }.should be_true
        term.exited?.should be_false
        report = term.diagnostics
        report.should contain("child_terminated=false")
        report.should contain("reader_finished=true")
        report.should contain("ArgumentError")
        report.should contain("ANSI-256 index must be 0-255 or -1, got 999")
        report.should contain("ready")
      end
    end

    it "treats a normal PTY slave hangup as EOF and retains final output" do
      Termisu::Testing.terminal("sh", ["-c", "printf final-output"]) do |term|
        term.wait_until { term.reader_finished? }.should be_true
        term.wait_for_exit.try(&.success?).should be_true
        report = term.diagnostics
        report.should contain("reader_finished=true")
        report.should contain("reader_error=none")
        report.should contain("final-output")
      end
    end
  end

  describe "#wait_for_exit" do
    it "distinguishes reader failure from a later nonzero exit" do
      check_reader_completion("printf 'final\\033[38;5;999m'", "ANSI-256 index must be 0-255 or -1, got 999")
    end

    # Darwin may keep the controlling PTY open until the child exits.
    {% unless flag?(:darwin) %}
      it "distinguishes early PTY EOF from a later nonzero exit" do
        check_reader_completion("printf final; exec 0<&- 1>&- 2>&-", "reader_error=none")
      end
    {% end %}
  end

  describe "#wait_until" do
    it "returns true as soon as the condition holds" do
      Termisu::Testing.terminal("sh", ["-c", "printf ready; exec sleep 5"]) do |term|
        term.get_by_text("ready").should be_true

        elapsed = Time.measure do
          term.wait_until(1.second) { true }.should be_true
        end
        elapsed.should be < 100.milliseconds
      end
    end

    it "returns false once the timeout elapses without the condition" do
      Termisu::Testing.terminal("sh", ["-c", "exec sleep 5"]) do |term|
        elapsed = Time.measure do
          term.wait_until(120.milliseconds) { false }.should be_false
        end
        elapsed.should be >= 120.milliseconds
        elapsed.should be < 1.second
      end
    end
  end

  describe "#wait_stable" do
    it "returns true once output quiesces" do
      Termisu::Testing.terminal("sh", ["-c", "printf hello; exec sleep 5"]) do |term|
        term.wait_stable(quiet_for: 40.milliseconds).should be_true
      end
    end

    it "returns false at the deadline when output never quiesces" do
      # Writes every ~20ms so a 300ms quiet window is never reached.
      Termisu::Testing.terminal("sh", ["-c", "while :; do printf x; sleep 0.02; done"]) do |term|
        elapsed = Time.measure do
          term.wait_stable(quiet_for: 300.milliseconds, timeout: 700.milliseconds).should be_false
        end
        elapsed.should be >= 600.milliseconds
        elapsed.should be < 3.seconds
      end
    end
  end
end
