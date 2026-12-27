require "./e2e_helper"

# Port of e2e/tests/showcase.test.ts — drives bin/showcase.
private def with_showcase(&)
  requires_binary "bin/showcase"
  Termisu::Testing.terminal("bin/showcase", cols: 100, rows: 50) do |term|
    term.get_by_text("TERMISU SHOWCASE").should be_true
    yield term
  end
end

private def showcase_output(io, marker, following = nil)
  output = IO::Memory.new
  bytes = Bytes.new(8192)
  while output.size < 512 * 1024
    count = io.read(bytes)
    break if count.zero?
    output.write(bytes[0, count])
    captured = output.to_s
    if start = captured.byte_index(marker)
      return captured unless following
      return captured if captured.byte_index(following, start + marker.bytesize)
    end
  end
  fail "Missing showcase output: #{marker.inspect}"
end

private def signal_showcase(child : Process, signal : Signal) : Bool
  return false if child.terminated?
  child.signal(signal)
  true
rescue error
  raise error unless child.terminated?
  false
end

private def with_showcase_pauses(term : Termisu::Testing::Terminal, &)
  child = term.@pty.process
  stop = Channel(Nil).new
  done = Channel(Exception?).new(1)
  spawn do
    error = nil
    begin
      loop do
        break unless signal_showcase(child, Signal::STOP)
        select
        when stop.receive?
          break
        when timeout(120.milliseconds)
        end
        break unless signal_showcase(child, Signal::CONT)
        select
        when stop.receive?
          break
        when timeout(1.millisecond)
        end
      end
    rescue ex
      error = ex
    ensure
      begin
        signal_showcase(child, Signal::CONT)
      rescue ex
        error ||= ex
      end
      done.send(error)
    end
  end
  begin
    yield
  ensure
    stop.close
    if error = done.receive
      raise error
    end
  end
end

describe "Showcase pause signalling" do
  it "does not signal an exited and reaped child" do
    child = Process.new("true")
    child.wait.success?.should be_true
    signal_showcase(child, Signal::STOP).should be_false
    signal_showcase(child, Signal::CONT).should be_false
  end
end

describe "Showcase application (e2e)" do
  describe "header" do
    it "renders the title, Unicode box and subtitle" do
      with_showcase do |term|
        term.get_by_text("TERMISU SHOWCASE").should be_true
        term.get_by_text(/╔.*═.*╗/).should be_true
        term.get_by_text(/Pure Crystal Terminal UI Library/).should be_true
        term.get_by_text(/\d+x\d+/).should be_true
      end
    end
  end

  describe "sections" do
    ["ANSI-8 Colors:", "Bright Colors:", "Text Attributes:", "Combined:",
     "ANSI-256 Palette:", "Hex Colors:", "Background Colors:"].each do |label|
      it "renders the #{label} section" do
        with_showcase { |term| term.get_by_text(label).should be_true }
      end
    end

    it "renders text attributes and combinations" do
      with_showcase do |term|
        term.get_by_text("Normal").should be_true
        term.get_by_text("Bold+Underline").should be_true
        term.get_by_text("Reverse").should be_true
        term.get_by_text("Strike").should be_true
        term.get_by_text("Dim+Italic").should be_true
      end
    end

    it "renders truecolor + conversion labels" do
      with_showcase do |term|
        term.get_by_text(/RGB TrueColor.*colors/).should be_true
        term.get_by_text(/16\.7M colors/).should be_true
        term.get_by_text(/Color Conversion.*RGB.*ANSI/).should be_true
        term.get_by_text("RGB:").should be_true
        term.get_by_text("256:").should be_true
        term.get_by_text("8:").should be_true
      end
    end

    it "shows hex color values and backgrounds" do
      with_showcase do |term|
        %w[#FF0000 #00FF00 #0000FF #FFFF00 #FF00FF #00FFFF].each do |hex|
          term.get_by_text(hex).should be_true
        end
        term.get_by_text(/Text on colored backgrounds/).should be_true
      end
    end
  end

  describe "interactive section" do
    it "matches cursor markers across a split UTF-8 character in PTY output" do
      output = "\e[?25h" + "x" * 8185 + "●\e[?2026l"
      showcase_output(IO::Memory.new(output), "\e[?25h", "\e[?2026l").should eq(output)
    end

    it "fits the text sunset above the log, hides it when crowded and restores the gradient" do
      requires_binary "bin/showcase"
      Termisu::Testing.terminal("bin/showcase", cols: 100, rows: 30,
        env: {"TERMISU_SHOWCASE_IMAGE" => "sixel:0x16"}) do |term|
        term.get_by_text("g: image off").should be_true
        term.write("\x07")
        term.get_by_text("Key: 'g'").should be_true
        term.get_by_text("g: image off").should be_true
        term.write("g")
        term.get_by_text("." * 16 + "█" * 48).should be_true
        term.resize(80, 22)
        term.get_by_text("80x22").should be_true
        term.wait_until { term.screen.row_text(17).includes?("Running") }.should be_true
        term.resize(80, 24)
        term.get_by_text("." * 16 + "█" * 48).should be_true
        term.write("bc\e[I")
        term.get_by_text("Focus gained").should be_true
        term.get_by_text("." * 16 + "█" * 48).should be_true
        term.write("g")
        term.get_by_text("g: image off").should be_true
        term.wait_until { term.screen.row_text(17).includes?("█" * 64) }.should be_true
      end
    end

    {"kitty"      => "\e_Ga=T,t=d,f=24,i=1414332417,p=1,s=16,v=12,w=16,h=12,c=16,r=6,C=1,q=2,m=0;",
     "sixel:8x16" => "\eP0;1q\"1;1;128;96"}.each do |choice, header|
      it "emits #{choice} at the gradient only after g and removes it for goodbye" do
        requires_binary "bin/showcase"
        pty = Termisu::Testing::Pty.new("bin/showcase", cols: 80, rows: 30,
          env: {"TERM" => "xterm-256color", "TERMISU_SHOWCASE_IMAGE" => choice})
        begin
          pty.master.read_timeout = 5.seconds
          initial = showcase_output(pty.master, "Running")
          initial.should_not contain("\e_G")
          initial.should_not contain("\eP")
          pty.write("g")
          showcase_output(pty.master, "\e[18;9H#{header}")
          pty.write("q")
          goodbye = showcase_output(pty.master, "\e[?25h", "\e[?2026l")
          goodbye.split("\e[?25h", 2).last.should_not contain(header)
          if choice == "kitty"
            goodbye.rindex!("\e_Gq=2,d=I,i=1414332417,p=1,a=d\e\\").should be > (goodbye.rindex(header) || -1)
          end
        ensure
          pty.close
        end
      end
    end

    it "shows the quit hint, running status and spinner" do
      with_showcase do |term|
        term.get_by_text(/Press 'q' to quit/).should be_true
        term.get_by_text(/Running.*Frame/).should be_true
        term.get_by_text(/[⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏]/).should be_true
      end
    end

    it "keeps the controls and event log visible after resizing" do
      with_showcase do |term|
        term.resize(80, 24)
        term.get_by_text(/80x24/).should be_true
        term.write("12345")
        term.get_by_text("Key: '5'").should be_true
        term.get_by_text("Termisu on GitHub").should be_true
        term.get_by_text("Press 'q' to quit").should be_true
      end
    end

    it "shows rendering controls and focus reports alongside the palette" do
      with_showcase do |term|
        term.get_by_text("Termisu on GitHub").should be_true
        term.get_by_text(/Double +Curly +Dotted +Dashed/).should be_true
        term.write("c")
        term.get_by_text("[C] Auto:").should be_true
        term.write("b")
        term.get_by_text("ACS on").should be_true
        term.write("\e[O")
        term.get_by_text("Focus lost").should be_true
        term.write("\e[I")
        term.get_by_text("Focus gained").should be_true
        term.get_by_text("Focus: gained").should be_true
        term.write("bc")
        term.get_by_text("[C] Fixed: RGB").should be_true
        term.get_by_text(/╔.*═.*╗/).should be_true
        term.get_by_text("ANSI-8 Colors:").should be_true
      end
    end
    it "echoes a wide key without overwriting its second column" do
      with_showcase do |term|
        term.write("中")
        term.get_by_text("Key: '中'").should be_true
      end
    end

    it "keeps the full RGB gradient above the event log at 30 rows" do
      with_showcase do |term|
        term.resize(100, 30)
        term.get_by_text("100x30").should be_true
        term.wait_until { (17..22).all? { |row| term.screen.row_text(row).includes?("█" * 64) } }.should be_true
        term.get_by_text("Press 'q' to quit").should be_true
      end
    end

    it "echoes modified letters instead of running shortcuts" do
      with_showcase do |term|
        term.write("\x02")
        term.get_by_text("Key: 'b'").should be_true
        term.get_by_text("B: Unicode").should be_true
        term.write("\x11")
        term.get_by_text("Key: 'q'").should be_true
        term.write("C")
        term.get_by_text("[C] Auto:").should be_true
      end
    end

    it "echoes a key press with byte and hex" do
      with_showcase do |term|
        term.write("a")
        term.get_by_text(/Key:.*'a'/).should be_true
        term.get_by_text(/byte=97/).should be_true
        term.get_by_text(/hex=0x61/).should be_true
      end
    end

    it "handles a number key" do
      with_showcase do |term|
        term.write("5")
        term.get_by_text(/Key:.*'5'/).should be_true
      end
    end
  end

  describe "layout snapshot" do
    it "matches the snapshot (spinner/frame/dots masked)" do
      with_showcase do |term|
        term.get_by_text(/Running.*Frame/).should be_true # status line rendered
        assert_snapshot(term, "showcase", mask: [
          /[⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏]/, # spinner glyph
          /Frame \d+/,    # frame counter
          /●+/,           # animated status dots
        ])
      end
    end
  end

  describe "exit handling" do
    it "shows the goodbye message on 'q'" do
      with_showcase do |term|
        term.write("q")
        goodbye_visible = term.get_by_text(/Goodbye/)
        STDERR.puts term.diagnostics unless goodbye_visible
        goodbye_visible.should be_true
        term.get_by_text(/Termisu/).should be_true
        term.wait_for_exit.try(&.success?).should be_true
      end
    end

    it "exits on uppercase 'Q'" do
      with_showcase do |term|
        term.write("Q")
        goodbye_visible = term.get_by_text(/Goodbye/)
        STDERR.puts term.diagnostics unless goodbye_visible
        goodbye_visible.should be_true
        term.wait_for_exit.try(&.success?).should be_true
      end
    end

    it "shows the final goodbye after the child is paused and resumed" do
      with_showcase do |term|
        term.write("Q")
        term.get_by_text("Thanks").should be_true
        with_showcase_pauses(term) do
          goodbye_visible = term.get_by_text("Goodbye! 👋")
          STDERR.puts term.diagnostics unless goodbye_visible
          goodbye_visible.should be_true
        end
        term.wait_for_exit.try(&.success?).should be_true
      end
    end
  end
end
