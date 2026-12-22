require "spec"
require "../../../src/termisu"
require "../../../src/termisu/testing"
require "../../support/pty_release"

describe Termisu::Testing::Pty do
  it "shares a single status between reap, timed waits and close" do
    PtyRelease.with_child("echo ready", 9) do |args, release|
      pty = Termisu::Testing::Pty.new("sh", args)
      result = Channel(Int32?).new(1)
      begin
        pty.master.read_timeout = 3.seconds
        pty.master.gets.try(&.strip).should eq("ready")
        spawn { result.send(pty.reap) }
        pty.wait_for_exit(50.milliseconds).should be_nil
        release.print "go"
        release.flush
        status = pty.wait_for_exit(3.seconds) || fail "Timed out waiting for PTY child #{pty.process.pid}"
        status.exit_signal?.should be_nil
        status.exit_code?.should eq(9)
        pty.close
        select
        when code = result.receive
          code.should eq(9)
        when timeout(1.second)
          fail "reap did not return the shared status"
        end
        pty.reap.should eq(9)
      ensure
        pty.close
      end
    end
  end

  it "kills and reaps a child that ignores hangup" do
    pty = Termisu::Testing::Pty.new("sh", ["-c", "trap '' HUP TERM; echo ready; exec sleep 10"])
    begin
      pty.master.read_timeout = 3.seconds
      pty.master.gets.try(&.strip).should eq("ready")
      elapsed = Time.measure { pty.close }
      elapsed.should be < 3.seconds
      pty.master.closed?.should be_true
      pty.process.terminated?.should be_true
      pty.wait_for_exit(Time::Span.zero).try(&.exit_signal?).should eq(Signal::KILL)
      pty.reap.should be_nil
      pty.close
    ensure
      pty.close
    end
  end
end
