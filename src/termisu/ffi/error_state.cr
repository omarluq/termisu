{% if flag?(:unix) %}
  lib LibC
    {% unless LibC.has_method?(:pthread_key_create) %}
      {% if flag?(:darwin) %}
        alias PthreadKeyT = ULong
      {% else %}
        alias PthreadKeyT = UInt
      {% end %}
      fun pthread_key_create(key : PthreadKeyT*, destructor : Void* ->) : Int
      fun pthread_getspecific(key : PthreadKeyT) : Void*
      fun pthread_setspecific(key : PthreadKeyT, value : Void*) : Int
    {% end %}
  end
{% else %}
  class Thread
    property termisu_ffi_error : String?
  end
{% end %}

module Termisu::FFI::ErrorState
  {% if flag?(:unix) %}
    # Host pthreads need not be Crystal threads. TLS isn't a GC root, so store
    # length-prefixed native bytes and let pthreads free them on thread exit.
    KEY = begin
      result = LibC.pthread_key_create(out key, ->(data : Void*) { LibC.free(data) })
      raise RuntimeError.from_os_error("pthread_key_create", Errno.new(result)) unless result == 0
      key
    end

    private def self.bytes : Bytes
      data = LibC.pthread_getspecific(KEY).as(Int32*)
      return Bytes.empty if data.null?
      Bytes.new((data + 1).as(UInt8*), data.value)
    end

    def self.set(message : String) : Nil
      clear
      data = LibC.malloc(LibC::SizeT.new(message.bytesize) + sizeof(Int32)).as(Int32*)
      return if data.null?
      data.value = message.bytesize
      (data + 1).as(UInt8*).copy_from(message.to_unsafe, message.bytesize)
      LibC.free(data) unless LibC.pthread_setspecific(KEY, data) == 0
    end

    def self.clear : Nil
      data = LibC.pthread_getspecific(KEY)
      LibC.free(data) if data && LibC.pthread_setspecific(KEY, Pointer(Void).null) == 0
    end

    def self.current : String
      String.new(bytes)
    end
  {% else %}
    def self.current : String
      Thread.current.termisu_ffi_error || ""
    end

    private def self.bytes : Bytes
      current.to_slice
    end

    def self.set(message : String) : Nil
      Thread.current.termisu_ffi_error = message
    end

    def self.clear : Nil
      Thread.current.termisu_ffi_error = nil
    end
  {% end %}

  # Returns the current thread's error length in bytes, excluding the terminator.
  def self.length : UInt64
    bytes.size.to_u64
  end

  # Copies the current thread's error, truncating to fit the byte capacity
  # *buffer_len* including the NUL terminator. Returns the bytes copied excluding
  # the terminator, or zero without writing for a null buffer or zero capacity.
  def self.copy_to(buffer : UInt8*, buffer_len : UInt64) : UInt64
    return 0_u64 if buffer.null? || buffer_len == 0_u64

    message = bytes
    count = Math.min(message.size.to_u64, buffer_len - 1_u64).to_i
    buffer.copy_from(message.to_unsafe, count) if count > 0
    buffer[count] = 0_u8
    count.to_u64
  end

  def self.format(ex : Exception) : String
    msg = ex.message
    msg ? "#{ex.class.name}: #{msg}" : ex.class.name
  end
end
