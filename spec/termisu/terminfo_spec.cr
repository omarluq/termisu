require "../spec_helper"

# The accessor examples below are gated on `Terminfo.new` succeeding, and that check
# runs when they are *declared* — before any example body can set `ENV["TERM"]`. With
# TERM unset the whole group would silently go pending, so pin a default here instead
# of inheriting whatever the invoking shell happens to export. Examples that care about
# a specific TERM still set and restore it themselves.
ENV["TERM"] ||= "xterm-256color"

describe Termisu::Terminfo do
  describe "#initialize" do
    it "creates a Terminfo instance" do
      # Ensure TERM is set for CI environments
      ENV["TERM"] ||= "xterm"
      term = Termisu::Terminfo.new
      term.should be_a(Termisu::Terminfo)
    end

    it "raises error when TERM environment variable not set" do
      original_term = ENV["TERM"]?

      begin
        ENV.delete("TERM")
        expect_raises(Exception, /TERM environment variable not set/) do
          Termisu::Terminfo.new
        end
      ensure
        ENV["TERM"] = original_term if original_term
      end
    end

    it "falls back to builtin capabilities when database unavailable" do
      # Set a fake terminal name that won't be in database
      original_term = ENV["TERM"]?

      begin
        ENV["TERM"] = "nonexistent-fake-terminal-xyz"
        term = Termisu::Terminfo.new
        term.should be_a(Termisu::Terminfo)
        # Should have fallback values
        term.clear_screen_seq.should be_a(String)
      ensure
        ENV["TERM"] = original_term if original_term
      end
    end
  end

  describe "sequence accessors" do
    if TerminfoHelpers.terminfo_available?
      it "provides enter_ca_seq accessor" do
        term = Termisu::Terminfo.new
        term.enter_ca_seq.should be_a(String)
      end
    else
      pending "provides enter_ca_seq accessor (terminfo unavailable on this system)"
    end

    if TerminfoHelpers.terminfo_available?
      it "provides exit_ca_seq accessor" do
        term = Termisu::Terminfo.new
        term.exit_ca_seq.should be_a(String)
      end
    else
      pending "provides exit_ca_seq accessor (terminfo unavailable on this system)"
    end

    if TerminfoHelpers.terminfo_available?
      it "provides show_cursor_seq accessor" do
        term = Termisu::Terminfo.new
        term.show_cursor_seq.should be_a(String)
      end
    else
      pending "provides show_cursor_seq accessor (terminfo unavailable on this system)"
    end

    if TerminfoHelpers.terminfo_available?
      it "provides hide_cursor_seq accessor" do
        term = Termisu::Terminfo.new
        term.hide_cursor_seq.should be_a(String)
      end
    else
      pending "provides hide_cursor_seq accessor (terminfo unavailable on this system)"
    end

    if TerminfoHelpers.terminfo_available?
      it "provides clear_screen_seq accessor" do
        term = Termisu::Terminfo.new
        term.clear_screen_seq.should be_a(String)
        term.clear_screen_seq.should_not be_empty
      end
    else
      pending "provides clear_screen_seq accessor (terminfo unavailable on this system)"
    end

    if TerminfoHelpers.terminfo_available?
      it "provides reset_attrs_seq accessor" do
        term = Termisu::Terminfo.new
        term.reset_attrs_seq.should be_a(String)
      end
    else
      pending "provides reset_attrs_seq accessor (terminfo unavailable on this system)"
    end

    if TerminfoHelpers.terminfo_available?
      it "provides underline_seq accessor" do
        term = Termisu::Terminfo.new
        term.underline_seq.should be_a(String)
      end
    else
      pending "provides underline_seq accessor (terminfo unavailable on this system)"
    end

    if TerminfoHelpers.terminfo_available?
      it "provides bold_seq accessor" do
        term = Termisu::Terminfo.new
        term.bold_seq.should be_a(String)
      end
    else
      pending "provides bold_seq accessor (terminfo unavailable on this system)"
    end

    if TerminfoHelpers.terminfo_available?
      it "provides blink_seq accessor" do
        term = Termisu::Terminfo.new
        term.blink_seq.should be_a(String)
      end
    else
      pending "provides blink_seq accessor (terminfo unavailable on this system)"
    end

    if TerminfoHelpers.terminfo_available?
      it "provides reverse_seq accessor" do
        term = Termisu::Terminfo.new
        term.reverse_seq.should be_a(String)
      end
    else
      pending "provides reverse_seq accessor (terminfo unavailable on this system)"
    end

    if TerminfoHelpers.terminfo_available?
      it "provides enter_keypad_seq accessor" do
        term = Termisu::Terminfo.new
        term.enter_keypad_seq.should be_a(String)
      end
    else
      pending "provides enter_keypad_seq accessor (terminfo unavailable on this system)"
    end

    if TerminfoHelpers.terminfo_available?
      it "provides exit_keypad_seq accessor" do
        term = Termisu::Terminfo.new
        term.exit_keypad_seq.should be_a(String)
      end
    else
      pending "provides exit_keypad_seq accessor (terminfo unavailable on this system)"
    end
  end

  describe "builtin fallback behavior" do
    it "uses xterm fallback for unknown terminals" do
      original_term = ENV["TERM"]?

      begin
        ENV["TERM"] = "totally-unknown-terminal"
        term = Termisu::Terminfo.new

        # Should get xterm fallback values
        term.clear_screen_seq.should eq("\e[H\e[2J")
        term.bold_seq.should eq("\e[1m")
        term.underline_seq.should eq("\e[4m")
      ensure
        ENV["TERM"] = original_term if original_term
      end
    end

    it "uses linux fallback for linux terminals" do
      original_term = ENV["TERM"]?

      begin
        ENV["TERM"] = "linux-unknown"
        term = Termisu::Terminfo.new

        # Should get linux fallback values
        term.clear_screen_seq.should eq("\e[H\e[J")
        term.reset_attrs_seq.should eq("\e[m")
      ensure
        ENV["TERM"] = original_term if original_term
      end
    end
  end

  describe "capability array sizes" do
    if TerminfoHelpers.terminfo_available?
      it "has 12 function capabilities" do
        term = Termisu::Terminfo.new
        # Verify all 12 accessors work
        [
          term.enter_ca_seq,
          term.exit_ca_seq,
          term.show_cursor_seq,
          term.hide_cursor_seq,
          term.clear_screen_seq,
          term.reset_attrs_seq,
          term.underline_seq,
          term.bold_seq,
          term.blink_seq,
          term.reverse_seq,
          term.enter_keypad_seq,
          term.exit_keypad_seq,
        ].size.should eq(12)
      end
    else
      pending "has 12 function capabilities (terminfo unavailable on this system)"
    end
  end

  describe "escape sequence format" do
    if TerminfoHelpers.terminfo_available?
      it "returns ANSI escape sequences" do
        term = Termisu::Terminfo.new

        # Clear screen should have escape sequence
        term.clear_screen_seq.should contain("\e")
      end
    else
      pending "returns ANSI escape sequences (terminfo unavailable on this system)"
    end

    if TerminfoHelpers.terminfo_available?
      it "bold capability contains escape sequence" do
        term = Termisu::Terminfo.new
        term.bold_seq.should contain("\e")
      end
    else
      pending "bold capability contains escape sequence (terminfo unavailable on this system)"
    end
  end

  describe "integration with subsystems" do
    if TerminfoHelpers.terminfo_available?
      it "integrates with Database for loading" do
        term = Termisu::Terminfo.new
        # If we get here, Database integration worked
        term.should be_a(Termisu::Terminfo)
      end
    else
      pending "integrates with Database for loading (terminfo unavailable on this system)"
    end

    if TerminfoHelpers.terminfo_available?
      it "integrates with Parser for parsing" do
        term = Termisu::Terminfo.new
        # Parser should have extracted capabilities
        term.clear_screen_seq.should be_a(String)
      end
    else
      pending "integrates with Parser for parsing (terminfo unavailable on this system)"
    end

    it "integrates with Builtin for fallback" do
      original_term = ENV["TERM"]?

      begin
        ENV["TERM"] = "fake-terminal"
        term = Termisu::Terminfo.new
        # Builtin fallback should provide capabilities
        term.clear_screen_seq.should_not be_empty
      ensure
        ENV["TERM"] = original_term if original_term
      end
    end

    if TerminfoHelpers.terminfo_available?
      it "integrates with Capabilities for indices" do
        term = Termisu::Terminfo.new
        # Capabilities indices should map correctly
        term.should be_a(Termisu::Terminfo)
      end
    else
      pending "integrates with Capabilities for indices (terminfo unavailable on this system)"
    end
  end

  describe "error recovery" do
    it "gracefully handles database load failures" do
      original_term = ENV["TERM"]?

      begin
        ENV["TERM"] = "nonexistent-term"
        term = Termisu::Terminfo.new
        # Should fall back to builtin without crashing
        term.clear_screen_seq.should be_a(String)
      ensure
        ENV["TERM"] = original_term if original_term
      end
    end

    it "gracefully handles parse failures" do
      original_term = ENV["TERM"]?

      begin
        ENV["TERM"] = "fake"
        term = Termisu::Terminfo.new
        # Should use builtin fallback
        term.should be_a(Termisu::Terminfo)
      ensure
        ENV["TERM"] = original_term if original_term
      end
    end
  end

  describe "common terminal types" do
    it "works with xterm" do
      original_term = ENV["TERM"]?

      begin
        ENV["TERM"] = "xterm"
        term = Termisu::Terminfo.new
        term.clear_screen_seq.should_not be_empty
      ensure
        ENV["TERM"] = original_term if original_term
      end
    end

    it "works with linux" do
      original_term = ENV["TERM"]?

      begin
        ENV["TERM"] = "linux"
        term = Termisu::Terminfo.new
        term.clear_screen_seq.should_not be_empty
      ensure
        ENV["TERM"] = original_term if original_term
      end
    end
  end

  describe "runtime capability composition" do
    it "writes vt52 cursor coordinates as single bytes" do
      data = create_sparse_terminfo_data({"cup" => "\eY%p1%' '%+%c%p2%' '%+%c"})
      with_mock_terminfo_database("zterm-termisu-vt52", data) do
        Termisu::Terminfo.new.cursor_position_seq(2, 128).to_slice.should eq(Bytes[27, 89, 34, 160])
      end
    end

    it "ignores vt100 padding before caching static and parameterized output" do
      data = create_sparse_terminfo_data({
        "clear" => "\e[H\e[J$<50>",
        "cup"   => "\e[%i%p1%d;%p2%dH$<5>",
        "cuf"   => "$<.5*>\e[%p1%d$<2.5/>C$<1*/>$<2/*>",
      })

      with_mock_terminfo_database("zterm-termisu-padding", data) do
        term = Termisu::Terminfo.new
        term.clear_screen_seq.should eq("\e[H\e[J")
        term.cup_is_standard?.should be_true
        term.cursor_position_seq(3, 8).should eq("\e[4;9H")
        term.cursor_forward_seq(3).should eq("\e[3C")
      end
    end

    it "preserves literal bytes, malformed padding and markers formed by substitution" do
      literal = "\x9b$$<>$<.>$<1.>$<1**>$<abc>$<5"
      data = create_sparse_terminfo_data({"clear" => "$<3>#{literal}", "cuf" => "$<%p1%d>"})

      with_mock_terminfo_database("zterm-termisu-literals", data) do
        term = Termisu::Terminfo.new
        term.clear_screen_seq.should eq(literal)
        term.cursor_forward_seq(5).should eq("$<5>")
      end
    end

    it "stores only production output capabilities for builtin fallback" do
      original_term = ENV["TERM"]?

      begin
        term_name = "termisu-missing-runtime-caps"
        ENV["TERM"] = term_name
        Termisu::Terminfo.clear_caps_cache

        Termisu::Terminfo.new
        caps = Termisu::Terminfo.cached_caps?(term_name)
        caps.should_not be_nil
        caps = caps.as(Hash(String, String))

        caps.size.should eq(Termisu::Terminfo::Capabilities::REQUIRED_FUNCS.size)
        caps.keys.sort!.should eq(Termisu::Terminfo::Capabilities::REQUIRED_FUNCS.sort)
      ensure
        Termisu::Terminfo.clear_caps_cache
        if original_term
          ENV["TERM"] = original_term
        else
          ENV.delete("TERM")
        end
      end
    end

    it "uses complete OSC window title pairs with or without a malformed cvvis" do
      [{"\e]2;", "\a", [] of String}, {"\e]0;", "\e\\", ["cvvis"]}].each do |prefix, suffix, malformed|
        data = create_sparse_terminfo_data({"tsl" => prefix, "fsl" => suffix}, malformed)
        with_mock_terminfo_database("zterm-title", data) do
          term = Termisu::Terminfo.new
          term.to_status_line_seq.should eq(prefix)
          term.from_status_line_seq.should eq(suffix)
        end
      end
    end

    it "falls back as a pair for incomplete or unrelated status lines" do
      [
        {"tsl" => "\e]2;"},
        {"fsl" => "\e\\"},
        {"tsl" => "\eF", "fsl" => "\r"},
        {"tsl" => "\e]1;", "fsl" => "\a"},
        {"tsl" => "\e]2;", "fsl" => "\r"},
      ].each do |caps|
        with_mock_terminfo_database("zterm-status", create_sparse_terminfo_data(caps)) do
          term = Termisu::Terminfo.new
          term.to_status_line_seq.should eq("\e]0;")
          term.from_status_line_seq.should eq("\a")
        end
      end
    end

    it "keeps required and cursor capabilities when a title offset is invalid" do
      caps = {"clear" => "custom-clear", "cvvis" => "visible", "tsl" => "\e]2;"}
      with_mock_terminfo_database("zterm-invalid-title", create_sparse_terminfo_data(caps, ["fsl"])) do
        term = Termisu::Terminfo.new
        term.clear_screen_seq.should eq("custom-clear")
        term.blink_cursor_seq.should eq("visible")
        term.to_status_line_seq.should eq("\e]0;")
        term.from_status_line_seq.should eq("\a")
      end
    end

    it "loads valid required and optional cursor capabilities together" do
      data = create_sparse_terminfo_data({"clear" => "custom-clear", "cvvis" => "very-visible"})
      with_mock_terminfo_database("zterm-valid-cvvis", data) do
        term = Termisu::Terminfo.new
        term.clear_screen_seq.should eq("custom-clear")
        term.blink_cursor_seq.should eq("very-visible")
      end
    end

    it "keeps required capabilities when the optional cvvis offset is invalid" do
      data = create_sparse_terminfo_data({"clear" => "custom-clear$<5>"}, ["cvvis"])
      with_mock_terminfo_database("zterm-invalid-cvvis", data) do
        term = Termisu::Terminfo.new
        term.clear_screen_seq.should eq("custom-clear")
        term.blink_cursor_seq.should be_empty
      end
    end

    it "still falls back to builtins when a required capability offset is invalid" do
      data = create_sparse_terminfo_data({"clear" => "custom-clear", "cvvis" => "very-visible"}, ["cup"])
      with_mock_terminfo_database("zterm-invalid-cup", data) do
        term = Termisu::Terminfo.new
        term.clear_screen_seq.should eq("\e[H\e[2J")
        term.blink_cursor_seq.should be_empty
      end
    end

    it "combines custom database output with function builtins and ignores a malformed key" do
      data = create_sparse_terminfo_data({"clear" => "custom-clear"}, ["kf1"])

      with_mock_terminfo_database("zterm-termisu-custom", data) do
        term = Termisu::Terminfo.new
        caps = Termisu::Terminfo.cached_caps?("zterm-termisu-custom")
        caps.should_not be_nil
        caps = caps.as(Hash(String, String))

        term.clear_screen_seq.should eq("custom-clear")
        term.bold_seq.should eq("\e[1m")
        caps.size.should eq(Termisu::Terminfo::Capabilities::REQUIRED_FUNCS.size)
        caps.keys.sort!.should eq(Termisu::Terminfo::Capabilities::REQUIRED_FUNCS.sort)
        caps.has_key?("kf1").should be_false
      end
    end

    if TerminfoHelpers.terminfo_db_available?("xterm")
      it "combines a real database with function builtins only" do
        original_term = ENV["TERM"]?

        begin
          ENV["TERM"] = "xterm"
          Termisu::Terminfo.clear_caps_cache

          data = Termisu::Terminfo::Database.new("xterm").load
          parsed = Termisu::Terminfo::Parser.parse(
            data,
            Termisu::Terminfo::Capabilities::REQUIRED_FUNCS + %w(cvvis acsc smacs rmacs enacs csr ind ri)
          )
          expected = parsed.dup
          builtins = Termisu::Terminfo::Builtin.funcs_for("xterm")
          title = Termisu::Terminfo::Parser.parse?(data, ["tsl", "fsl"])
          if title && {"\e]0;", "\e]2;"}.includes?(title["tsl"]?) && {"\a", "\e\\"}.includes?(title["fsl"]?)
            expected.merge!(title)
          end
          Termisu::Terminfo::Capabilities::REQUIRED_FUNCS.each_with_index do |name, index|
            expected[name] ||= builtins[index]
          end

          Termisu::Terminfo.new
          Termisu::Terminfo.cached_caps?("xterm").should eq(expected)
        ensure
          Termisu::Terminfo.clear_caps_cache
          if original_term
            ENV["TERM"] = original_term
          else
            ENV.delete("TERM")
          end
        end
      end
    else
      pending "real database runtime composition (no xterm terminfo on this system)"
    end
  end

  describe "cross-init capability cache" do
    it "caches the merged caps hash by TERM and hits it on subsequent inits" do
      original_term = ENV["TERM"]?

      begin
        ENV["TERM"] = "xterm"
        Termisu::Terminfo.clear_caps_cache
        Termisu::Terminfo.cached_caps?("xterm").should be_nil

        first = Termisu::Terminfo.new
        cached = Termisu::Terminfo.cached_caps?("xterm")
        cached.should_not be_nil

        second = Termisu::Terminfo.new
        # A cache hit leaves the stored hash object untouched; a miss would
        # rebuild and replace it with a new object.
        Termisu::Terminfo.cached_caps?("xterm").should be(cached)

        second.clear_screen_seq.should eq(first.clear_screen_seq)
        second.cup_seq.should eq(first.cup_seq)
        second.bold_seq.should eq(first.bold_seq)
      ensure
        Termisu::Terminfo.clear_caps_cache
        ENV["TERM"] = original_term if original_term
      end
    end

    it "keys cached capabilities by TERM so terminals do not collide" do
      original_term = ENV["TERM"]?

      begin
        Termisu::Terminfo.clear_caps_cache

        ENV["TERM"] = "linux-unknown"
        linux_term = Termisu::Terminfo.new
        ENV["TERM"] = "totally-unknown-terminal"
        xterm_term = Termisu::Terminfo.new

        linux_term.clear_screen_seq.should eq("\e[H\e[J")
        xterm_term.clear_screen_seq.should eq("\e[H\e[2J")
        Termisu::Terminfo.cached_caps?("linux-unknown").should_not be_nil
        Termisu::Terminfo.cached_caps?("totally-unknown-terminal").should_not be_nil
      ensure
        Termisu::Terminfo.clear_caps_cache
        ENV["TERM"] = original_term if original_term
      end
    end

    it "serializes concurrent cold cache access" do
      original_term = ENV["TERM"]?

      begin
        term_name = "termisu-concurrent-missing"
        ENV["TERM"] = term_name
        Termisu::Terminfo.clear_caps_cache
        worker_count = 8
        ready = Atomic(Int32).new(0)
        start = Atomic(Bool).new(false)
        results = Array(String | Exception | Nil).new(worker_count, nil)
        threads = Array(Thread).new(worker_count)

        worker_count.times do |index|
          threads << Thread.new do
            ready.add(1)
            until start.get
              Thread.yield
            end
            results[index] = Termisu::Terminfo.new.clear_screen_seq
          rescue ex
            results[index] = ex
          end
        end

        until ready.get == worker_count
          Thread.yield
        end
        start.set(true)
        threads.each(&.join)
        results.should eq(Array.new(worker_count, "\e[H\e[2J"))

        caps = Termisu::Terminfo.cached_caps?(term_name)
        caps.should_not be_nil
        caps.as(Hash(String, String)).keys.sort!.should eq(
          Termisu::Terminfo::Capabilities::REQUIRED_FUNCS.sort
        )
      ensure
        Termisu::Terminfo.clear_caps_cache
        if original_term
          ENV["TERM"] = original_term
        else
          ENV.delete("TERM")
        end
      end
    end
  end

  describe "cursor positioning (cup capability)" do
    it "provides cup_seq accessor" do
      original_term = ENV["TERM"]?

      begin
        ENV["TERM"] = "xterm"
        term = Termisu::Terminfo.new
        term.cup_seq.should be_a(String)
        term.cup_seq.should_not be_empty
      ensure
        ENV["TERM"] = original_term if original_term
      end
    end

    it "generates cursor position sequence for origin" do
      original_term = ENV["TERM"]?

      begin
        ENV["TERM"] = "xterm"
        term = Termisu::Terminfo.new
        # 0-based coordinates, cup has %i which increments to 1-based
        seq = term.cursor_position_seq(0, 0)
        seq.should eq("\e[1;1H")
      ensure
        ENV["TERM"] = original_term if original_term
      end
    end

    it "generates cursor position sequence for arbitrary position" do
      original_term = ENV["TERM"]?

      begin
        ENV["TERM"] = "xterm"
        term = Termisu::Terminfo.new
        # Row 9, Col 19 (0-based) -> 10;20 (1-based)
        seq = term.cursor_position_seq(9, 19)
        seq.should eq("\e[10;20H")
      ensure
        ENV["TERM"] = original_term if original_term
      end
    end

    it "generates cursor position sequence for bottom-right of 80x24 terminal" do
      original_term = ENV["TERM"]?

      begin
        ENV["TERM"] = "xterm"
        term = Termisu::Terminfo.new
        # Row 23, Col 79 (0-based) -> 24;80 (1-based)
        seq = term.cursor_position_seq(23, 79)
        seq.should eq("\e[24;80H")
      ensure
        ENV["TERM"] = original_term if original_term
      end
    end

    it "uses builtin cup for unknown terminals" do
      original_term = ENV["TERM"]?

      begin
        ENV["TERM"] = "fake-unknown-terminal"
        term = Termisu::Terminfo.new
        seq = term.cursor_position_seq(4, 9)
        # Should still work with builtin fallback
        seq.should eq("\e[5;10H")
      ensure
        ENV["TERM"] = original_term if original_term
      end
    end
  end

  describe "color sequence methods" do
    it "provides setaf_seq accessor" do
      original_term = ENV["TERM"]?

      begin
        ENV["TERM"] = "xterm"
        term = Termisu::Terminfo.new
        term.setaf_seq.should be_a(String)
        term.setaf_seq.should_not be_empty
      ensure
        ENV["TERM"] = original_term if original_term
      end
    end

    it "provides setab_seq accessor" do
      original_term = ENV["TERM"]?

      begin
        ENV["TERM"] = "xterm"
        term = Termisu::Terminfo.new
        term.setab_seq.should be_a(String)
        term.setab_seq.should_not be_empty
      ensure
        ENV["TERM"] = original_term if original_term
      end
    end

    it "generates foreground color sequence" do
      original_term = ENV["TERM"]?

      begin
        # Use a fake terminal to ensure builtin fallback is used
        ENV["TERM"] = "fake-unknown-terminal"
        term = Termisu::Terminfo.new
        seq = term.foreground_color_seq(1)
        seq.should eq("\e[38;5;1m")
      ensure
        ENV["TERM"] = original_term if original_term
      end
    end

    it "generates background color sequence" do
      original_term = ENV["TERM"]?

      begin
        # Use a fake terminal to ensure builtin fallback is used
        ENV["TERM"] = "fake-unknown-terminal"
        term = Termisu::Terminfo.new
        seq = term.background_color_seq(4)
        seq.should eq("\e[48;5;4m")
      ensure
        ENV["TERM"] = original_term if original_term
      end
    end

    it "handles 256 color indices with builtin" do
      original_term = ENV["TERM"]?

      begin
        # Use a fake terminal to ensure builtin fallback is used
        ENV["TERM"] = "fake-unknown-terminal"
        term = Termisu::Terminfo.new
        term.foreground_color_seq(196).should eq("\e[38;5;196m")
        term.background_color_seq(255).should eq("\e[48;5;255m")
      ensure
        ENV["TERM"] = original_term if original_term
      end
    end
  end

  describe "capability caching" do
    it "caches cup capability for performance" do
      original_term = ENV["TERM"]?

      begin
        ENV["TERM"] = "xterm"
        term = Termisu::Terminfo.new
        # Multiple calls should return same value (cached)
        cup1 = term.cup_seq
        cup2 = term.cup_seq
        cup1.should eq(cup2)
        cup1.should_not be_empty
      ensure
        ENV["TERM"] = original_term if original_term
      end
    end

    it "caches setaf capability for performance" do
      original_term = ENV["TERM"]?

      begin
        ENV["TERM"] = "xterm"
        term = Termisu::Terminfo.new
        setaf1 = term.setaf_seq
        setaf2 = term.setaf_seq
        setaf1.should eq(setaf2)
      ensure
        ENV["TERM"] = original_term if original_term
      end
    end

    it "caches setab capability for performance" do
      original_term = ENV["TERM"]?

      begin
        ENV["TERM"] = "xterm"
        term = Termisu::Terminfo.new
        setab1 = term.setab_seq
        setab2 = term.setab_seq
        setab1.should eq(setab2)
      ensure
        ENV["TERM"] = original_term if original_term
      end
    end
  end

  describe "cursor movement sequences (parametrized)" do
    it "generates cursor forward sequence" do
      original_term = ENV["TERM"]?

      begin
        ENV["TERM"] = "fake-unknown-terminal"
        term = Termisu::Terminfo.new
        term.cursor_forward_seq(5).should eq("\e[5C")
      ensure
        ENV["TERM"] = original_term if original_term
      end
    end

    it "generates cursor backward sequence" do
      original_term = ENV["TERM"]?

      begin
        ENV["TERM"] = "fake-unknown-terminal"
        term = Termisu::Terminfo.new
        term.cursor_backward_seq(3).should eq("\e[3D")
      ensure
        ENV["TERM"] = original_term if original_term
      end
    end

    it "generates cursor up sequence" do
      original_term = ENV["TERM"]?

      begin
        ENV["TERM"] = "fake-unknown-terminal"
        term = Termisu::Terminfo.new
        term.cursor_up_seq(2).should eq("\e[2A")
      ensure
        ENV["TERM"] = original_term if original_term
      end
    end

    it "generates cursor down sequence" do
      original_term = ENV["TERM"]?

      begin
        ENV["TERM"] = "fake-unknown-terminal"
        term = Termisu::Terminfo.new
        term.cursor_down_seq(4).should eq("\e[4B")
      ensure
        ENV["TERM"] = original_term if original_term
      end
    end

    it "generates column address sequence (0-based to 1-based)" do
      original_term = ENV["TERM"]?

      begin
        ENV["TERM"] = "fake-unknown-terminal"
        term = Termisu::Terminfo.new
        # Column 9 (0-based) -> 10 (1-based)
        term.column_address_seq(9).should eq("\e[10G")
      ensure
        ENV["TERM"] = original_term if original_term
      end
    end

    it "generates row address sequence (0-based to 1-based)" do
      original_term = ENV["TERM"]?

      begin
        ENV["TERM"] = "fake-unknown-terminal"
        term = Termisu::Terminfo.new
        # Row 14 (0-based) -> 15 (1-based)
        term.row_address_seq(14).should eq("\e[15d")
      ensure
        ENV["TERM"] = original_term if original_term
      end
    end
  end

  describe "line editing sequences (parametrized)" do
    it "generates erase characters sequence" do
      original_term = ENV["TERM"]?

      begin
        ENV["TERM"] = "fake-unknown-terminal"
        term = Termisu::Terminfo.new
        term.erase_chars_seq(10).should eq("\e[10X")
      ensure
        ENV["TERM"] = original_term if original_term
      end
    end

    it "generates insert lines sequence" do
      original_term = ENV["TERM"]?

      begin
        ENV["TERM"] = "fake-unknown-terminal"
        term = Termisu::Terminfo.new
        term.insert_lines_seq(3).should eq("\e[3L")
      ensure
        ENV["TERM"] = original_term if original_term
      end
    end

    it "generates delete lines sequence" do
      original_term = ENV["TERM"]?

      begin
        ENV["TERM"] = "fake-unknown-terminal"
        term = Termisu::Terminfo.new
        term.delete_lines_seq(2).should eq("\e[2M")
      ensure
        ENV["TERM"] = original_term if original_term
      end
    end
  end

  describe "extended attribute sequences" do
    it "returns dim sequence (SGR 2)" do
      original_term = ENV["TERM"]?

      begin
        ENV["TERM"] = "fake-unknown-terminal"
        term = Termisu::Terminfo.new
        term.dim_seq.should eq("\e[2m")
      ensure
        ENV["TERM"] = original_term if original_term
      end
    end

    it "returns italic sequence (SGR 3)" do
      original_term = ENV["TERM"]?

      begin
        ENV["TERM"] = "fake-unknown-terminal"
        term = Termisu::Terminfo.new
        term.italic_seq.should eq("\e[3m")
      ensure
        ENV["TERM"] = original_term if original_term
      end
    end

    it "returns hidden sequence (SGR 8)" do
      original_term = ENV["TERM"]?

      begin
        ENV["TERM"] = "fake-unknown-terminal"
        term = Termisu::Terminfo.new
        term.hidden_seq.should eq("\e[8m")
      ensure
        ENV["TERM"] = original_term if original_term
      end
    end

    it "dim sequence contains escape character" do
      original_term = ENV["TERM"]?

      begin
        ENV["TERM"] = "xterm"
        term = Termisu::Terminfo.new
        term.dim_seq.should contain("\e")
      ensure
        ENV["TERM"] = original_term if original_term
      end
    end

    it "italic sequence contains escape character" do
      original_term = ENV["TERM"]?

      begin
        ENV["TERM"] = "xterm"
        term = Termisu::Terminfo.new
        term.italic_seq.should contain("\e")
      ensure
        ENV["TERM"] = original_term if original_term
      end
    end

    it "hidden sequence contains escape character" do
      original_term = ENV["TERM"]?

      begin
        ENV["TERM"] = "xterm"
        term = Termisu::Terminfo.new
        term.hidden_seq.should contain("\e")
      ensure
        ENV["TERM"] = original_term if original_term
      end
    end
  end
end
