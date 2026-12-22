# Keep the child alive independently of PTY input and reader completion.
module PtyRelease
  def self.with_child(setup : String, exit_code : Int32, &) : Nil
    script = <<-SH
      #{setup}
      attempts=0
      until [ -s "$1" ]; do
        [ "$attempts" -lt 200 ] || exit 124
        sleep 0.05
        attempts=$((attempts + 1))
      done
      exit #{exit_code}
      SH
    File.tempfile("termisu-release") do |release|
      yield ["-c", script, "sh", release.path], release
    ensure
      release.delete
    end
  end
end
