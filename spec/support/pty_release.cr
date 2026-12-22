# Keep the child alive independently of PTY input and reader completion.
module PtyRelease
  # Yields arguments for `sh` and a release file. Write nonempty data to the file
  # and flush it to let the child exit with `exit_code`. On timeout it exits with 124.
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
