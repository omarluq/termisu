require "spec"
require "../../../src/termisu"
require "../../../src/termisu/testing"

describe Termisu::Testing::Pty do
  it "kills and reaps a child that ignores hangup" do
    pty = Termisu::Testing::Pty.new("sh", ["-c", "trap '' HUP TERM; echo ready; exec sleep 10"])
    begin
      pty.master.read_timeout = 3.seconds
      pty.master.gets.try(&.strip).should eq("ready")
      elapsed = Time.measure { pty.close }
      elapsed.should be < 3.seconds
      pty.master.closed?.should be_true
      pty.process.terminated?.should be_true
      pty.reap.should be_nil
      pty.close
    ensure
      pty.close
    end
  end
end
