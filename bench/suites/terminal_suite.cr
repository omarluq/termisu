require "./buffer_suite"

module Termisu::Bench::TerminalSuite
  extend self

  # Keep real Terminal formatting and caching, but exclude device I/O and resizing.
  private class MeasuringTerminal < Terminal
    getter sink = NullRenderer.new

    def size : {Int32, Int32}
      {80, 24}
    end

    def write(data : String, columns_advanced = 0) : Nil
      sink.write(data, columns_advanced)
    end

    def write(data : Bytes, columns_advanced = 0) : Nil
      sink.write(data, columns_advanced)
    end
  end

  # Exercise Renderer#apply_sgr with Terminal's real granular emitters.
  class FallbackTerminfo < Terminfo
    def attrs_are_standard? : Bool
      false
    end
  end

  def run(config : BenchConfig = BenchConfig.from_env) : Array(BenchGroup)
    capture = BenchCapture.new(config)
    info = Terminfo.new
    raise "expected standard SGR and CUP capabilities" unless info.attrs_are_standard? && info.cup_is_standard?
    measure(capture, info, "Terminal")
    measure(capture, FallbackTerminfo.new, "Renderer fallback")
    [BenchGroup.new("Escape emission (two transitions/op)", capture.results)]
  end

  private def measure(capture : BenchCapture, info : Terminfo, name : String) : Nil
    terminal = MeasuringTerminal.new(terminfo: info)
    sink = terminal.sink
    reset = -> { sink.reset_metrics }
    metrics = -> { sink.metrics }
    terminal.apply_sgr(Color.red, Color.blue, Attribute::None, nil, nil, Attribute::None)
    capture.report("#{name} SGR", before_sample: reset, sample_metrics: metrics) do
      sgr_pair(terminal)
      sink.emitted_bytes
    end
    return unless info.attrs_are_standard?
    capture.report("Terminal CUP", before_sample: reset, sample_metrics: metrics) do
      terminal.move_cursor(79, 23)
      terminal.move_cursor(0, 0)
      sink.emitted_bytes
    end
  ensure
    terminal.try &.close
  end

  private def sgr_pair(terminal : Terminal) : Nil
    rgb = Color.rgb(128, 64, 200)
    terminal.apply_sgr(rgb, Color.blue, Attribute::Bold, Color.red, Color.blue, Attribute::None)
    terminal.apply_sgr(Color.red, Color.blue, Attribute::None, rgb, Color.blue, Attribute::Bold)
  end
end
