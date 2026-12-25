require "./e2e_helper"

describe "retained graphics" do
  it "positions images, removes them before handoff, redraws once and cleans up on close" do
    requires_binary "bin/images-fixture"
    pty = Termisu::Testing::Pty.new("bin/images-fixture", cols: 20, rows: 8,
      env: {"TERM" => "xterm-256color"})
    output = IO::Memory.new
    begin
      pty.master.read_timeout = 3.seconds
      bytes = Bytes.new(4096)
      while output.size < 64 * 1024
        count = pty.master.read(bytes)
        break if count.zero?
        output.write(bytes[0, count])
        break if output.to_s.includes?("CLOSED")
      end
    ensure
      pty.close
    end
    frames = output.to_s.split("HANDOFF")
    frames.size.should eq(2)
    frames.last.should contain("CLOSED")
    frames.each do |frame|
      frame.scan(/\e_Ga=T/).size.should eq(1)
      frame.should contain("\e[2;3H\e_Ga=T,t=d,f=24,i=1414332417,p=1")
      frame.should contain("\e[3;6H\eP0;1q\"1;1;8;12")
      frame.index!("\e_Gq=2,d=I,i=1414332417,p=1,a=d\e\\").should be > frame.index!("\eP0;1q")
    end
  end
end
