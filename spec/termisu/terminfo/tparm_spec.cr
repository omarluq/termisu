require "../../spec_helper"

describe Termisu::Terminfo::Tparm do
  describe ".process" do
    describe "literal output" do
      it "returns literal characters unchanged" do
        Termisu::Terminfo::Tparm.process("hello").should eq("hello")
      end

      it "handles empty string" do
        Termisu::Terminfo::Tparm.process("").should eq("")
      end

      it "outputs literal percent with %%" do
        Termisu::Terminfo::Tparm.process("100%%").should eq("100%")
      end

      it "preserves escape sequences" do
        Termisu::Terminfo::Tparm.process("\e[H").should eq("\e[H")
      end
    end

    describe "parameter operations (%p1-%p9)" do
      it "pushes and outputs first parameter" do
        Termisu::Terminfo::Tparm.process("%p1%d", 42).should eq("42")
      end

      it "pushes and outputs second parameter" do
        Termisu::Terminfo::Tparm.process("%p2%d", 10, 20).should eq("20")
      end

      it "handles multiple parameters" do
        Termisu::Terminfo::Tparm.process("%p1%d;%p2%d", 5, 10).should eq("5;10")
      end

      it "returns 0 for missing parameter" do
        Termisu::Terminfo::Tparm.process("%p3%d", 1, 2).should eq("0")
      end

      it "handles all 9 parameters" do
        result = Termisu::Terminfo::Tparm.process(
          "%p1%d%p2%d%p3%d%p4%d%p5%d%p6%d%p7%d%p8%d%p9%d",
          1, 2, 3, 4, 5, 6, 7, 8, 9
        )
        result.should eq("123456789")
      end
    end

    describe "output formats" do
      it "outputs decimal with %d" do
        Termisu::Terminfo::Tparm.process("%p1%d", 123).should eq("123")
      end

      it "outputs string with %s" do
        Termisu::Terminfo::Tparm.process("%p1%s", 456).should eq("456")
      end

      it "outputs character with %c" do
        Termisu::Terminfo::Tparm.process("%p1%c", 65).should eq("A")
      end

      it "writes raw control and high bytes with %c, substituting 0x80 for zero" do
        {0 => 128, 1 => 1, 10 => 10, 27 => 27, 127 => 127, 255 => 255, -1 => 255, 257 => 1}.each do |value, byte|
          Termisu::Terminfo::Tparm.process("%p1%c!", value).to_slice.should eq(Bytes[byte.to_u8, 33])
        end
      end

      it "handles zero with %d" do
        Termisu::Terminfo::Tparm.process("%p1%d", 0).should eq("0")
      end

      it "handles negative numbers with %d" do
        Termisu::Terminfo::Tparm.process("%p1%d", -5).should eq("-5")
      end

      it "parses constants, flags, width and precision at byte offsets after multibyte literals" do
        Termisu::Terminfo::Tparm.process("é%{42}%d").should eq("é42")
        Termisu::Terminfo::Tparm.process("界%p1%:05d·%p1%:-6.4X", 42).should eq("界00042·002A  ")
      end

      it "pads decimal fields with spaces or zeroes" do
        Termisu::Terminfo::Tparm.process("%p1%2d", 7).should eq(" 7")
        Termisu::Terminfo::Tparm.process("%p1%02d", 7).should eq("07")
        Termisu::Terminfo::Tparm.process("%p1%02d", -7).should eq("-7")
      end

      it "supports integer precision and hexadecimal conversions" do
        Termisu::Terminfo::Tparm.process("%p1%2.2d", 7).should eq("07")
        Termisu::Terminfo::Tparm.process("%p1%2.2X", 15).should eq("0F")
        Termisu::Terminfo::Tparm.process("%p1%2.2x", 255).should eq("ff")
      end

      it "supports integer precision without a field width" do
        Termisu::Terminfo::Tparm.process("%p1%.2d", 7).should eq("07")
        Termisu::Terminfo::Tparm.process("%p1%.2x", 15).should eq("0f")
      end

      it "outputs hexadecimal and octal without a field width" do
        Termisu::Terminfo::Tparm.process("%p1%x", 42).should eq("2a")
        Termisu::Terminfo::Tparm.process("%p1%X", 42).should eq("2A")
        Termisu::Terminfo::Tparm.process("%p1%o", 42).should eq("52")
      end

      it "applies alternate form only to octal and hexadecimal conversions" do
        Termisu::Terminfo::Tparm.process("%p1%:#d", 42).should eq("42")
        Termisu::Terminfo::Tparm.process("%p1%:#08d", 42).should eq("00000042")
        Termisu::Terminfo::Tparm.process("%p1%:#o", 42).should eq("052")
        Termisu::Terminfo::Tparm.process("%p1%:#x", 42).should eq("0x2a")
        Termisu::Terminfo::Tparm.process("%p1%:#X", 42).should eq("0X2A")
      end

      it "applies octal alternate form after precision" do
        Termisu::Terminfo::Tparm.process("%p1%:#.2o", 1).should eq("01")
        Termisu::Terminfo::Tparm.process("%p1%:#.0o", 0).should eq("0")
      end

      it "supports direct non-ambiguous format flags" do
        Termisu::Terminfo::Tparm.process("%p1%#x", 42).should eq("0x2a")
        Termisu::Terminfo::Tparm.process("%p1% d", 42).should eq(" 42")
      end

      it "formats negative hexadecimal and octal values as unsigned integers" do
        Termisu::Terminfo::Tparm.process("%p1%x", -1).should eq("ffffffff")
        Termisu::Terminfo::Tparm.process("%p1%2.2X", -1).should eq("FFFFFFFF")
        Termisu::Terminfo::Tparm.process("%p1%o", -1).should eq("37777777777")
      end

      it "uses wrapped unsigned values for hexadecimal zero handling" do
        value = 4_294_967_296_i64
        Termisu::Terminfo::Tparm.process("%p1%:#x", value).should eq("0")
        Termisu::Terminfo::Tparm.process("%p1%.0x", value).should eq("")
      end
    end

    describe "constants" do
      it "pushes integer constant with %{n}" do
        Termisu::Terminfo::Tparm.process("%{42}%d").should eq("42")
      end

      it "pushes character constant with %'c'" do
        Termisu::Terminfo::Tparm.process("%'A'%d").should eq("65")
      end

      it "handles multi-digit integer constants" do
        Termisu::Terminfo::Tparm.process("%{123}%d").should eq("123")
      end
    end

    describe "%i increment operation" do
      it "increments first two parameters" do
        Termisu::Terminfo::Tparm.process("%i%p1%d;%p2%d", 0, 0).should eq("1;1")
      end

      it "increments only first param when only one provided" do
        Termisu::Terminfo::Tparm.process("%i%p1%d", 5).should eq("6")
      end

      it "works with cup capability format" do
        # Standard cup: \e[%i%p1%d;%p2%dH
        result = Termisu::Terminfo::Tparm.process("\e[%i%p1%d;%p2%dH", 0, 0)
        result.should eq("\e[1;1H")
      end

      it "converts 0-based to 1-based coordinates" do
        result = Termisu::Terminfo::Tparm.process("\e[%i%p1%d;%p2%dH", 4, 9)
        result.should eq("\e[5;10H")
      end
    end

    describe "arithmetic operations" do
      it "adds with %+" do
        Termisu::Terminfo::Tparm.process("%p1%p2%+%d", 3, 5).should eq("8")
      end

      it "subtracts with %-" do
        Termisu::Terminfo::Tparm.process("%p1%p2%-%d", 10, 3).should eq("7")
      end

      it "multiplies with %*" do
        Termisu::Terminfo::Tparm.process("%p1%p2%*%d", 4, 5).should eq("20")
      end

      it "divides with %/" do
        Termisu::Terminfo::Tparm.process("%p1%p2%/%d", 20, 4).should eq("5")
      end

      it "truncates division toward zero and keeps the dividend's sign for the remainder" do
        format = "%p1%p2%/%d:%p1%p2%m%d"
        Termisu::Terminfo::Tparm.process(format, -3, 2).should eq("-1:-1")
        Termisu::Terminfo::Tparm.process(format, 3, -2).should eq("-1:1")
        Termisu::Terminfo::Tparm.process(format, -3, -2).should eq("1:-1")
      end

      it "handles division by zero gracefully" do
        Termisu::Terminfo::Tparm.process("%p1%p2%/%d", 10, 0).should eq("0")
      end

      it "calculates modulo with %m" do
        Termisu::Terminfo::Tparm.process("%p1%p2%m%d", 17, 5).should eq("2")
      end

      it "handles modulo by zero gracefully" do
        Termisu::Terminfo::Tparm.process("%p1%p2%m%d", 10, 0).should eq("0")
      end
    end

    describe "bitwise operations" do
      it "performs AND with %&" do
        Termisu::Terminfo::Tparm.process("%p1%p2%&%d", 0b1100, 0b1010).should eq("8")
      end

      it "performs OR with %|" do
        Termisu::Terminfo::Tparm.process("%p1%p2%|%d", 0b1100, 0b1010).should eq("14")
      end

      it "performs XOR with %^" do
        Termisu::Terminfo::Tparm.process("%p1%p2%^%d", 0b1100, 0b1010).should eq("6")
      end

      it "performs bitwise complement with %~" do
        # ~0 should be -1 in two's complement
        Termisu::Terminfo::Tparm.process("%p1%~%d", 0).should eq("-1")
      end
    end

    describe "comparison operations" do
      it "tests equality with %=" do
        Termisu::Terminfo::Tparm.process("%p1%p2%=%d", 5, 5).should eq("1")
        Termisu::Terminfo::Tparm.process("%p1%p2%=%d", 5, 3).should eq("0")
      end

      it "tests less than with %<" do
        Termisu::Terminfo::Tparm.process("%p1%p2%<%d", 3, 5).should eq("1")
        Termisu::Terminfo::Tparm.process("%p1%p2%<%d", 5, 3).should eq("0")
      end

      it "tests greater than with %>" do
        Termisu::Terminfo::Tparm.process("%p1%p2%>%d", 5, 3).should eq("1")
        Termisu::Terminfo::Tparm.process("%p1%p2%>%d", 3, 5).should eq("0")
      end
    end

    describe "logical operations" do
      it "performs logical AND with %A" do
        Termisu::Terminfo::Tparm.process("%p1%p2%A%d", 1, 1).should eq("1")
        Termisu::Terminfo::Tparm.process("%p1%p2%A%d", 1, 0).should eq("0")
        Termisu::Terminfo::Tparm.process("%p1%p2%A%d", 0, 1).should eq("0")
        Termisu::Terminfo::Tparm.process("%p1%p2%A%d", 0, 0).should eq("0")
      end

      it "performs logical OR with %O" do
        Termisu::Terminfo::Tparm.process("%p1%p2%O%d", 1, 1).should eq("1")
        Termisu::Terminfo::Tparm.process("%p1%p2%O%d", 1, 0).should eq("1")
        Termisu::Terminfo::Tparm.process("%p1%p2%O%d", 0, 1).should eq("1")
        Termisu::Terminfo::Tparm.process("%p1%p2%O%d", 0, 0).should eq("0")
      end

      it "performs logical NOT with %!" do
        Termisu::Terminfo::Tparm.process("%p1%!%d", 0).should eq("1")
        Termisu::Terminfo::Tparm.process("%p1%!%d", 1).should eq("0")
        Termisu::Terminfo::Tparm.process("%p1%!%d", 5).should eq("0")
      end
    end

    describe "string length with %l" do
      it "pushes string length" do
        # For terminfo, we convert number to string and get length
        Termisu::Terminfo::Tparm.process("%p1%l%d", 123).should eq("3")
        Termisu::Terminfo::Tparm.process("%p1%l%d", 12345).should eq("5")
      end
    end

    describe "variables" do
      it "stores and retrieves dynamic variables" do
        # Store in dynamic var 'a', retrieve it
        Termisu::Terminfo::Tparm.process("%p1%Pa%ga%d", 42).should eq("42")
      end

      it "handles multiple dynamic variables" do
        result = Termisu::Terminfo::Tparm.process("%p1%Pa%p2%Pb%ga%d%gb%d", 10, 20)
        result.should eq("1020")
      end

      it "stores and retrieves static variables" do
        # Store in static var 'A', retrieve it
        Termisu::Terminfo::Tparm.process("%p1%PA%gA%d", 99).should eq("99")
      end

      it "returns 0 for unset variables" do
        Termisu::Terminfo::Tparm.process("%gz%d").should eq("0")
      end
    end

    describe "conditional expressions (%? %t %e %;)" do
      it "evaluates then-part when condition is true" do
        result = Termisu::Terminfo::Tparm.process("%?%p1%tYES%;", 1)
        result.should eq("YES")
      end

      it "skips then-part when condition is false" do
        result = Termisu::Terminfo::Tparm.process("%?%p1%tYES%;", 0)
        result.should eq("")
      end

      it "evaluates else-part when condition is false" do
        result = Termisu::Terminfo::Tparm.process("%?%p1%tYES%eNO%;", 0)
        result.should eq("NO")
      end

      it "skips else-part when condition is true" do
        result = Termisu::Terminfo::Tparm.process("%?%p1%tYES%eNO%;", 1)
        result.should eq("YES")
      end

      it "handles simple nested structure" do
        # Simple test: if p1 then "A" else "B"
        format = "%?%p1%tA%eB%;"
        Termisu::Terminfo::Tparm.process(format, 1).should eq("A")
        Termisu::Terminfo::Tparm.process(format, 0).should eq("B")
      end
    end

    describe "real-world capability strings" do
      it "processes cup capability" do
        # Standard xterm cup: \e[%i%p1%d;%p2%dH
        cup = "\e[%i%p1%d;%p2%dH"
        Termisu::Terminfo::Tparm.process(cup, 0, 0).should eq("\e[1;1H")
        Termisu::Terminfo::Tparm.process(cup, 9, 19).should eq("\e[10;20H")
        Termisu::Terminfo::Tparm.process(cup, 23, 79).should eq("\e[24;80H")
      end

      it "processes setaf (256-color foreground)" do
        # setaf: \e[38;5;%p1%dm
        setaf = "\e[38;5;%p1%dm"
        Termisu::Terminfo::Tparm.process(setaf, 1).should eq("\e[38;5;1m")
        Termisu::Terminfo::Tparm.process(setaf, 196).should eq("\e[38;5;196m")
      end

      it "processes setab (256-color background)" do
        # setab: \e[48;5;%p1%dm
        setab = "\e[48;5;%p1%dm"
        Termisu::Terminfo::Tparm.process(setab, 0).should eq("\e[48;5;0m")
        Termisu::Terminfo::Tparm.process(setab, 255).should eq("\e[48;5;255m")
      end

      it "processes cub (cursor backward)" do
        # cub: \e[%p1%dD
        cub = "\e[%p1%dD"
        Termisu::Terminfo::Tparm.process(cub, 5).should eq("\e[5D")
      end

      it "processes cuf (cursor forward)" do
        # cuf: \e[%p1%dC
        cuf = "\e[%p1%dC"
        Termisu::Terminfo::Tparm.process(cuf, 10).should eq("\e[10C")
      end

      it "processes cuu (cursor up)" do
        # cuu: \e[%p1%dA
        cuu = "\e[%p1%dA"
        Termisu::Terminfo::Tparm.process(cuu, 3).should eq("\e[3A")
      end

      it "processes cud (cursor down)" do
        # cud: \e[%p1%dB
        cud = "\e[%p1%dB"
        Termisu::Terminfo::Tparm.process(cud, 7).should eq("\e[7B")
      end
    end

    describe "edge cases" do
      it "handles empty stack gracefully" do
        # Pop from empty stack should return 0
        Termisu::Terminfo::Tparm.process("%d").should eq("0")
      end

      it "handles trailing % without operation" do
        # Should handle gracefully
        Termisu::Terminfo::Tparm.process("test%").should eq("test")
      end

      it "handles very large numbers" do
        Termisu::Terminfo::Tparm.process("%p1%d", Int64::MAX).should eq(Int64::MAX.to_s)
      end

      it "handles negative parameters" do
        Termisu::Terminfo::Tparm.process("%p1%d", -100).should eq("-100")
      end

      it "handles unknown escape codes gracefully" do
        # Unknown codes should be silently ignored
        Termisu::Terminfo::Tparm.process("%z%p1%d", 5).should eq("5")
      end

      it "handles zero-length integer constants" do
        # %{} should push 0
        Termisu::Terminfo::Tparm.process("%{}%d").should eq("0")
      end
    end

    describe "static variable persistence" do
      it "persists static variables across separate calls" do
        # Clear any existing static vars first
        Termisu::Terminfo::Tparm::Processor.clear_static_vars

        # First call: store value in static var A
        Termisu::Terminfo::Tparm.process("%{42}%PA")

        # Second call: retrieve from static var A
        result = Termisu::Terminfo::Tparm.process("%gA%d")
        result.should eq("42")
      end

      it "does not persist dynamic variables across calls" do
        # First call: store in dynamic var
        Termisu::Terminfo::Tparm.process("%{99}%Pa")

        # Second call: dynamic var should be unset (returns 0)
        result = Termisu::Terminfo::Tparm.process("%ga%d")
        result.should eq("0")
      end
    end

    describe "nested conditionals" do
      it "handles conditionals with escape codes in branches" do
        # If p1 > 5 then output p1 else output "X"
        format = "%?%p1%{5}%>%t%p1%d%eX%;"
        Termisu::Terminfo::Tparm.process(format, 10).should eq("10")
        Termisu::Terminfo::Tparm.process(format, 3).should eq("X")
      end

      it "handles conditional without else" do
        # If p1 then output "Y"
        format = "%?%p1%tY%;"
        Termisu::Terminfo::Tparm.process(format, 1).should eq("Y")
        Termisu::Terminfo::Tparm.process(format, 0).should eq("")
      end

      it "handles multiple sequential conditionals" do
        # Two separate conditionals in sequence
        # Note: Each conditional is independent
        format1 = "%?%p1%tA%;"
        format2 = "%?%p2%tB%;"

        # Test them separately
        Termisu::Terminfo::Tparm.process(format1, 1).should eq("A")
        Termisu::Terminfo::Tparm.process(format2, 0, 1).should eq("B")
      end

      it "evaluates nested conditionals in a selected then branch" do
        format = "%?%p1%tA%?%p2%tB%eC%;D%eE%;"

        Termisu::Terminfo::Tparm.process(format, 1, 1).should eq("ABD")
        Termisu::Terminfo::Tparm.process(format, 1, 0).should eq("ACD")
      end

      it "evaluates nested conditionals in a selected else branch" do
        format = "%?%p1%tA%?%p2%tB%eC%;D%eE%?%p2%tF%eG%;H%;"

        Termisu::Terminfo::Tparm.process(format, 0, 1).should eq("EFH")
        Termisu::Terminfo::Tparm.process(format, 0, 0).should eq("EGH")
      end
    end

    describe "chained operations" do
      it "handles chained arithmetic" do
        # ((p1 + p2) * 2) - 1
        result = Termisu::Terminfo::Tparm.process("%p1%p2%+%{2}%*%{1}%-%d", 3, 5)
        result.should eq("15") # ((3+5)*2)-1 = 15
      end

      it "handles chained comparisons in conditionals" do
        # If p1 > 0 AND p1 < 10 then "OK" else "NO"
        format = "%?%p1%{0}%>%p1%{10}%<%A%tOK%eNO%;"
        Termisu::Terminfo::Tparm.process(format, 5).should eq("OK")
        Termisu::Terminfo::Tparm.process(format, 0).should eq("NO")
        Termisu::Terminfo::Tparm.process(format, 15).should eq("NO")
      end
    end

    describe "complex real-world patterns" do
      it "processes single conditional capability" do
        # Simple conditional: if p1 then output reverse
        format = "%?%p1%t\e[7m%;"

        Termisu::Terminfo::Tparm.process(format, 1).should eq("\e[7m")
        Termisu::Terminfo::Tparm.process(format, 0).should eq("")
      end

      it "processes the ncurses xterm initc capability" do
        format = "\e]4;%p1%d;rgb:%p2%{255}%*%{1000}%/%2.2X/" +
                 "%p3%{255}%*%{1000}%/%2.2X/%p4%{255}%*%{1000}%/%2.2X\e\\"
        result = Termisu::Terminfo::Tparm.process(format, 16, 1000, 500, 0)

        result.should eq("\e]4;16;rgb:FF/7F/00\e\\")
      end

      it "processes nested xterm-256color setaf branches" do
        format = "\e[%?%p1%{8}%<%t3%p1%d%e%p1%{16}%<%t9%p1%{8}%-%d%e38;5;%p1%d%;m"

        Termisu::Terminfo::Tparm.process(format, 1).should eq("\e[31m")
        Termisu::Terminfo::Tparm.process(format, 9).should eq("\e[91m")
        Termisu::Terminfo::Tparm.process(format, 42).should eq("\e[38;5;42m")
      end

      it "processes ech (erase characters) capability" do
        # ech: \e[%p1%dX
        format = "\e[%p1%dX"
        Termisu::Terminfo::Tparm.process(format, 5).should eq("\e[5X")
      end

      it "processes hpa (horizontal position absolute)" do
        # hpa: \e[%i%p1%dG
        format = "\e[%i%p1%dG"
        Termisu::Terminfo::Tparm.process(format, 0).should eq("\e[1G")
        Termisu::Terminfo::Tparm.process(format, 79).should eq("\e[80G")
      end

      it "processes vpa (vertical position absolute)" do
        # vpa: \e[%i%p1%dd
        format = "\e[%i%p1%dd"
        Termisu::Terminfo::Tparm.process(format, 0).should eq("\e[1d")
        Termisu::Terminfo::Tparm.process(format, 23).should eq("\e[24d")
      end
    end
  end

  describe "ncurses differential" do
    if TerminfoHelpers.terminfo_db_available?("xterm-256color") &&
       TerminfoHelpers.xterm_tput_available?
      it "matches tput for representative xterm-256color capabilities" do
        data = Termisu::Terminfo::Database.new("xterm-256color").load
        caps = Termisu::Terminfo::Parser.parse(data, ["cup", "setaf", "setab"])

        [{"cup", [4, 9]}, {"setaf", [1]}, {"setaf", [9]}, {"setaf", [42]},
         {"setab", [12]}, {"setab", [200]}].each do |capability, params|
          actual = Termisu::Terminfo::Tparm.process(caps[capability], params.map(&.to_i64))
          expected = TerminfoHelpers.xterm_tput(capability, params)
          actual.to_slice.should eq(expected.to_slice)
        end
      end
    else
      pending "tparm differential (xterm-256color database or tput unavailable)"
    end

    if TerminfoHelpers.terminfo_db_available?("linux") &&
       TerminfoHelpers.linux_initc_tput_available?
      it "matches tput for Linux initc hexadecimal formatting" do
        data = Termisu::Terminfo::Database.new("linux").load
        initc = Termisu::Terminfo::Parser.parse(data, ["initc"])["initc"]
        params = [1, 1000, 500, 0]

        actual = Termisu::Terminfo::Tparm.process(initc, params.map(&.to_i64))
        expected = TerminfoHelpers.linux_tput("initc", params)
        actual.to_slice.should eq(expected.to_slice)
      end
    else
      pending "tparm Linux initc differential (database or tput unavailable)"
    end
  end
end
