require "weak_ref"
require "../../spec_helper"
require "../../../src/termisu_ffi"

private def failed_ffi_threads
  Array.new(16) do
    thread = Thread.new { termisu_destroy(0_u64) }
    thread.join
    WeakRef.new(thread)
  end
end

describe Termisu::FFI::ErrorState do
  it "stores and clears per-thread error text" do
    Termisu::FFI::ErrorState.clear
    Termisu::FFI::ErrorState.current.should eq("")

    Termisu::FFI::ErrorState.set("boom")
    Termisu::FFI::ErrorState.current.should eq("boom")

    Termisu::FFI::ErrorState.clear
    Termisu::FFI::ErrorState.current.should eq("")
  end

  it "releases failed threads without losing the caller's error" do
    Termisu::FFI::ErrorState.set(String.new("caller\0error".to_slice))
    threads = failed_ffi_threads
    3.times { GC.collect }
    # Conservative stack scanning can retain individual objects.
    threads.count(&.value).should be < threads.size
    Termisu::FFI::ErrorState.current.should eq("caller\0error")
  ensure
    Termisu::FFI::ErrorState.clear
  end

  it "formats exceptions with and without messages" do
    Termisu::FFI::ErrorState.format(RuntimeError.new("broken")).should eq("RuntimeError: broken")
    Termisu::FFI::ErrorState.format(Exception.new).should eq("Exception")
  end
end
