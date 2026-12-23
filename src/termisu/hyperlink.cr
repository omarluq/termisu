# Immutable OSC 8 target. Reuse the same link across a label; a stable id
# lets terminals group its fragments even after partial redraws.
class Termisu::Hyperlink
  getter uri : String
  getter id : String?
  getter opening : String

  def_equals_and_hash @uri, @id

  def initialize(@uri : String, *, @id : String? = nil)
    # Match bytes, not Unicode: malformed UTF-8 and C1 controls are unsafe too.
    unless uri.bytesize <= 2048 && uri.ascii_only? &&
           uri.matches?(/\A[A-Za-z][A-Za-z0-9+.\-]*:(?:[A-Za-z0-9._~:\/\?#\[\]@!$&'()*+,=\-]|%[0-9A-Fa-f]{2})+\z/)
      raise ArgumentError.new("expected an encoded absolute hyperlink URI (maximum 2048 bytes; encode ; as %3B)")
    end
    if id && !(id.ascii_only? && id.matches?(/\A[A-Za-z0-9._~-]{1,128}\z/))
      raise ArgumentError.new("expected 1–128 unreserved ASCII characters in hyperlink id")
    end
    @opening = "\e]8;#{id ? "id=#{id}" : ""};#{uri}\e\\"
  end
end
