require_relative "test_helper"
require "digest"

class CliInstallTest < Minitest::Test
  def test_each_runner_installs_its_verified_executable
    [
      ["Linux", "x86_64", "Linux", ["boringcache-linux-amd64"], "boringcache"],
      ["Darwin", "arm64", "macOS", ["boringcache-macos-universal", "libboringcache_xcode_cas-macos-universal.dylib"], "boringcache"],
      ["MINGW64_NT-10.0", "x86_64", "Windows", ["boringcache-windows-amd64.exe"], "boringcache.exe"],
      ["UCRT64_NT-10.0", "x86_64", "Windows", ["boringcache-windows-amd64.exe"], "boringcache.exe"]
    ].each do |system, arch, runner_os, assets, executable|
      install(system:, arch:, runner_os:, assets:) do |dir, output, status, requests|
        assert status.success?, output
        assert_equal ["v1.47.0 SHA256SUMS", "v1.47.0 SHA256SUMS.bundle", *assets.map { "v1.47.0 #{it}" }], requests
        assert_equal "binary #{assets.first}", File.read(File.join(dir, executable))
        assert_equal "binary #{assets.last}", File.read(File.join(dir, "libboringcache_xcode_cas.dylib")) if assets.size > 1
      end
    end
  end

  def test_an_explicit_canary_uses_its_github_release_assets
    install(assets: ["boringcache-windows-amd64.exe"], version: "vcli-canary-123456789") do |dir, output, status, requests|
      assert status.success?, output
      assert_equal [
        "https://github.com/boringcache/cli/releases/download/vcli-canary-123456789/SHA256SUMS",
        "https://github.com/boringcache/cli/releases/download/vcli-canary-123456789/boringcache-windows-amd64.exe"
      ], requests
      assert_equal "binary boringcache-windows-amd64.exe", File.read(File.join(dir, "boringcache.exe"))
    end
  end

  def test_mismatched_checksum_stops_before_installing
    install(assets: ["boringcache-windows-amd64.exe"], corrupt: true) do |dir, output, status|
      refute status.success?
      assert_includes output, "SHA256 checksum mismatch"
      refute File.exist?(File.join(dir, "boringcache.exe"))
    end
  end

  def test_missing_checksum_stops_before_installing
    install(assets: ["boringcache-windows-amd64.exe"], missing: true) do |dir, output, status|
      refute status.success?
      assert_includes output, "missing SHA256 checksum"
      refute File.exist?(File.join(dir, "boringcache.exe"))
    end
  end

  private
    def install(assets:, system: "MINGW64_NT-10.0", arch: "x86_64", runner_os: "Windows", version: "v1.47.0", corrupt: false, missing: false)
      Dir.mktmpdir("cli install") do |root|
        dir = File.join(root, "boringcache-cli")
        bin = File.join(root, "bin")
        fixtures = File.join(root, "fixtures")
        requests = File.join(root, "requests")
        FileUtils.mkdir_p([fixtures, bin])
        checksums = assets.map do |asset|
          bytes = "binary #{asset}"
          File.write(File.join(fixtures, asset), corrupt ? "#{bytes} changed" : bytes)
          "#{Digest::SHA256.hexdigest(bytes)}  #{asset}"
        end
        File.write(File.join(fixtures, "SHA256SUMS"), missing ? "" : checksums.join("\n"))
        File.write(File.join(fixtures, "SHA256SUMS.bundle"), "signature")
        File.write(File.join(fixtures, "install.sh"), <<~SH)
          test "$BORINGCACHE_INSTALLER_SOURCE_ONLY" = 1
          prepare_checksum_signature_verification() { VERIFY_CHECKSUM_SIGNATURE=1; }
          download_release_file() {
            echo "$1 $2" >> "$REQUESTS"
            cp "$FIXTURES/$2" "$3"
          }
          verify_checksum_signature() { test "$(cat "$1/SHA256SUMS.bundle")" = signature; }
          verify_checksum() { (cd "$1" && ruby "$VERIFY" SHA256SUMS "$2"); }
        SH
        {
          "uname" => %(if [ "$1" = -s ]; then echo "#{system}"; else echo "#{arch}"; fi),
          "curl" => <<~SH,
            while [ "$#" -gt 0 ]; do
              case "$1" in
                --output) destination="$2"; shift ;;
                https://install.boringcache.com/install.sh) cp "$FIXTURES/install.sh" "$destination" ;;
                https://github.com/boringcache/cli/releases/download/*)
                  echo "$1" >> "$REQUESTS"
                  cp "$FIXTURES/${1##*/}" . ;;
              esac
              shift
            done
          SH
          "cygpath" => 'printf "%s\n" "$2"'
        }.each do |name, body|
          path = File.join(bin, name)
          File.write(path, "#!/usr/bin/env bash\n#{body}\n")
          File.chmod(0o755, path)
        end
        script = File.join(Bench::ROOT, "scripts/install-boringcache.sh")
        env = { "PATH" => "#{bin}:#{ENV.fetch('PATH')}", "RUNNER_OS" => runner_os,
          "RUNNER_TEMP" => root, "GITHUB_PATH" => File.join(root, "path"), "CANDIDATE_CLI_ARTIFACT" => nil,
          "FIXTURES" => fixtures, "REQUESTS" => requests, "VERIFY" => File.join(Bench::ROOT, "scripts/verify-checksums.rb") }
        output, status = Open3.capture2e(env, "bash", script, version)
        yield dir, output, status, File.readlines(requests, chomp: true)
      end
    end
end
