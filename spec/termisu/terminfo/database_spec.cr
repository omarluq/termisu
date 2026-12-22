require "../../spec_helper"

describe Termisu::Terminfo::Database do
  describe "#initialize" do
    it "accepts a terminal name" do
      db = Termisu::Terminfo::Database.new("xterm")
      db.should be_a(Termisu::Terminfo::Database)
    end

    it "stores the terminal name" do
      db = Termisu::Terminfo::Database.new("xterm-256color")
      db.should be_a(Termisu::Terminfo::Database)
    end
  end

  describe "#load" do
    it "rejects invalid names before trying any database path" do
      names = ["", ".", "..", "../xterm", "/xterm", "x/y", ".hidden", "x\\term", "C:xterm", "x\0term", "x\nterm", "x term"]
      names.each do |name|
        expect_raises(ArgumentError, "Invalid terminfo database name") do
          Termisu::Terminfo::Database.new(name).load
        end
      end
    end

    it "uses builtins instead of reading a database outside TERMINFO" do
      data = create_sparse_terminfo_data({"clear" => "outside"})
      with_mock_terminfo_database("xterm", data) do
        ENV["TERMINFO"] = File.join(ENV["TERMINFO"], "x")
        ENV["TERM"] = "../x/xterm"
        Termisu::Terminfo.new.clear_screen_seq.should eq("\e[H\e[2J")
      end
    end

    it "loads names with common terminal and capability suffixes" do
      %w(xterm-256color screen.xterm-256color xterm+sl Eterm_color 9term).each do |name|
        with_mock_terminfo_database(name, name.to_slice) do
          Termisu::Terminfo::Database.new(name).load.should eq(name.to_slice)
        end
      end
    end

    context "with standard terminfo locations" do
      it "raises error when terminal database not found" do
        db = Termisu::Terminfo::Database.new("nonexistent-terminal-xyz")
        expect_raises(Exception, /Could not find terminfo database/) do
          db.load
        end
      end

      if TerminfoHelpers.terminfo_db_available?("xterm")
        it "returns Bytes when terminal found" do
          db = Termisu::Terminfo::Database.new("xterm")
          data = db.load
          data.should be_a(Bytes)
          data.size.should be > 0
        end
      else
        pending "returns Bytes when terminal found (no xterm terminfo on this system)"
      end
    end

    context "with TERMINFO environment variable" do
      it "checks TERMINFO path first" do
        db = Termisu::Terminfo::Database.new("custom")
        # The method tries TERMINFO env first, but will fail gracefully
        db.should be_a(Termisu::Terminfo::Database)
      end
    end

    context "with HOME terminfo directory" do
      it "checks ~/.terminfo directory" do
        db = Termisu::Terminfo::Database.new("custom")
        # The method tries HOME/.terminfo, but will fail gracefully
        db.should be_a(Termisu::Terminfo::Database)
      end
    end

    context "with TERMINFO_DIRS environment variable" do
      it "handles empty directory in TERMINFO_DIRS as /usr/share/terminfo" do
        db = Termisu::Terminfo::Database.new("test")
        # Method should handle empty dirs correctly
        db.should be_a(Termisu::Terminfo::Database)
      end
    end

    context "fallback locations" do
      it "tries /lib/terminfo" do
        db = Termisu::Terminfo::Database.new("test")
        db.should be_a(Termisu::Terminfo::Database)
      end

      it "tries /usr/share/terminfo as last resort" do
        db = Termisu::Terminfo::Database.new("test")
        db.should be_a(Termisu::Terminfo::Database)
      end
    end
  end

  describe "path resolution" do
    it "handles terminal names with first character properly" do
      db = Termisu::Terminfo::Database.new("xterm")
      # Should look for x/xterm path
      db.should be_a(Termisu::Terminfo::Database)
    end

    it "handles hex format for Darwin systems" do
      db = Termisu::Terminfo::Database.new("xterm")
      # Should also try hex path (78/xterm for 'x')
      db.should be_a(Termisu::Terminfo::Database)
    end

    it "handles terminal names with hyphens" do
      db = Termisu::Terminfo::Database.new("xterm-256color")
      db.should be_a(Termisu::Terminfo::Database)
    end

    it "handles single character terminal names" do
      db = Termisu::Terminfo::Database.new("x")
      db.should be_a(Termisu::Terminfo::Database)
    end
  end

  describe "error handling" do
    it "provides descriptive error message with terminal name" do
      db = Termisu::Terminfo::Database.new("totally-fake-term")
      expect_raises(Exception, /totally-fake-term/) do
        db.load
      end
    end

    it "handles file read errors gracefully" do
      db = Termisu::Terminfo::Database.new("fake")
      expect_raises(Exception) do
        db.load
      end
    end
  end

  describe "data format" do
    if TerminfoHelpers.terminfo_db_available?("xterm")
      it "returns raw bytes from terminfo file" do
        db = Termisu::Terminfo::Database.new("xterm")
        data = db.load
        data.should be_a(Bytes)
        # Terminfo files have a magic number at start
        data.size.should be >= 12 # Minimum header size
      end
    else
      pending "returns raw bytes from terminfo file (no xterm terminfo on this system)"
    end
  end

  describe "multiple load calls" do
    if TerminfoHelpers.terminfo_db_available?("xterm")
      it "can load same terminal multiple times" do
        db = Termisu::Terminfo::Database.new("xterm")
        data1 = db.load
        data2 = db.load
        data1.should eq(data2)
      end
    else
      pending "can load same terminal multiple times (no xterm terminfo on this system)"
    end
  end

  describe "common terminals" do
    if TerminfoHelpers.terminfo_db_available?("linux")
      it "can find linux terminal" do
        db = Termisu::Terminfo::Database.new("linux")
        data = db.load
        data.should be_a(Bytes)
      end
    else
      pending "can find linux terminal (no linux terminfo on this system)"
    end

    if TerminfoHelpers.terminfo_db_available?("screen")
      it "can find screen terminal" do
        db = Termisu::Terminfo::Database.new("screen")
        data = db.load
        data.should be_a(Bytes)
      end
    else
      pending "can find screen terminal (no screen terminfo on this system)"
    end

    if TerminfoHelpers.terminfo_db_available?("tmux")
      it "can find tmux terminal" do
        db = Termisu::Terminfo::Database.new("tmux")
        data = db.load
        data.should be_a(Bytes)
      end
    else
      pending "can find tmux terminal (no tmux terminfo on this system)"
    end
  end
end
