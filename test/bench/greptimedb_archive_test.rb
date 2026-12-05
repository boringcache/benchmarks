require_relative "test_helper"

class GreptimedbArchiveTest < Minitest::Test
  def test_ownership_repair_preserves_unchanged_archive_entries
    skip "requires Linux and passwordless sudo" unless RUBY_PLATFORM.include?("linux") &&
      system("sudo", "-n", "true", out: File::NULL, err: File::NULL)

    script = File.join(Bench::ROOT, "tools/run/greptimedb/overlay/build.sh")
    Dir.mktmpdir("greptimedb-archive") do |dir|
      make = File.join(dir, "make")
      File.write(make, "#!/bin/sh\nexit 0\n")
      File.chmod(0o755, make)

      roots = %w[cargo-registry cargo-git upstream/target].map { |path| File.join(dir, path) }
      roots.each { |path| FileUtils.mkdir_p(path) }
      restored = roots.map { |path| File.join(path, "restored") }
      restored.each { |path| File.write(path, "restored content") }
      change_times = restored.map { |path| File.stat(path).ctime }

      runner_uid = Process.uid
      runner_gid = Process.gid
      other_uid = runner_uid.zero? ? 65_534 : 0
      other_gid = runner_gid.zero? ? 65_534 : 0
      new_file = File.join(roots.first, "new source")
      new_library = File.join(roots.last, "libnew.rlib")
      outside = File.join(dir, "outside")
      [new_file, new_library, outside].each { |path| File.write(path, "new content") }
      link = File.join(roots[1], "symlink")
      File.symlink(outside, link)
      system("sudo", "-n", "chown", "-h", "--", "#{other_uid}:#{runner_gid}", new_file, exception: true)
      system("sudo", "-n", "chown", "-h", "--", "#{runner_uid}:#{other_gid}", new_library, exception: true)
      system("sudo", "-n", "chown", "-h", "--", "#{other_uid}:#{other_gid}", outside, link, exception: true)
      outside_change_time = File.stat(outside).ctime

      output, status = Open3.capture2e({ "PATH" => "#{dir}:#{ENV.fetch('PATH')}" }, "bash", script, chdir: dir)

      assert status.success?, output
      assert_equal change_times, restored.map { |path| File.stat(path).ctime }
      [new_file, new_library, link].each do |path|
        stat = File.lstat(path)
        assert_equal [runner_uid, runner_gid], [stat.uid, stat.gid], path
      end
      assert_equal outside_change_time, File.stat(outside).ctime
      assert_equal [other_uid, other_gid], [File.stat(outside).uid, File.stat(outside).gid]
    end
  end
end
