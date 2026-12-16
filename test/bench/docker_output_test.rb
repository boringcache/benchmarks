require_relative "test_helper"
require "open3"

class DockerOutputTest < Minitest::Test
  include BenchFixture

  DIGEST = "sha256:#{'b' * 64}"

  def setup
    super
    @catalog = Bench::Catalog.new
    @env = fixture_env.merge("BENCH_ROOT" => Bench::ROOT, "GITHUB_REPOSITORY" => "example/benchmarks",
      "BENCH_SCOPE" => "docker-lane-github-rolling-2")
    write "bin/docker", <<~'SH'
      #!/usr/bin/env bash
      echo "$*" >> "$STUB_LOG"
      if [ "$1" = buildx ]; then cat overlay/config.json; fi
    SH
    File.chmod(0o755, File.join(@root, "bin/docker"))
    arch = %w[arm64 aarch64].include?(Etc.uname[:machine]) ? "arm64" : "amd64"
    write "overlay/config.json", JSON.generate("os" => "linux", "architecture" => arch)
  end

  def test_all_docker_plans_publish_with_metadata
    Dir[File.join(Bench::ROOT, "tools/docker/*/case.toml")].each do |path|
      kase = TomlRB.load_file(path)
      assert_includes kase.fetch("setup"), "ghcr", path
      Dir[File.join(File.dirname(path), "**/.boringcache.toml")].each do |plan|
        command = TomlRB.load_file(plan).dig("adapters", "docker", "command")
        assert_includes command, "--push", plan
        refute_includes command, "--load", plan
        assert_includes command, "--metadata-file", plan
      end
    end
  end

  def test_native_image_by_digest
    kase, command = prepare("n8n")
    image = "ghcr.io/example/benchmarks-n8n/docker-lane-github-rolling-2"
    assert_includes command.each_cons(2).to_a, ["--tag", "#{image}:#{@upstream_sha}"]
    write "overlay/image-metadata.json", JSON.generate("containerimage.digest" => DIGEST)
    assert run_output(kase.check).success?
    assert_includes File.read(@env.fetch("STUB_LOG")), "#{image}@#{DIGEST}"
    write "overlay/config.json", JSON.generate("os" => "linux", "architecture" => "wrong")
    refute run_output(kase.check).success?
  end

  def test_semgrep_runs_both_checks_on_the_published_digest
    kase, = prepare("semgrep")
    write "overlay/image-metadata.json", JSON.generate("containerimage.digest" => DIGEST)
    assert run_output(kase.check).success?
    runs = File.readlines(@env.fetch("STUB_LOG")).grep(/^run /)
    assert_equal 2, runs.size
    runs.each { assert_includes it, "ghcr.io/example/benchmarks-semgrep/docker-lane-github-rolling-2@#{DIGEST}" }
  end

  def test_bake_checks_every_target_and_rejects_missing_metadata
    kase, command = prepare("discourse")
    tags = JSON.parse(File.read(File.join(@root, "overlay/bake-images.json")))
    assert_equal 8, tags.values.uniq.size
    tags.each do |target, tag|
      assert_includes command, "--set=#{target}.tags=#{tag}"
      assert_includes command, target
      assert_equal "ghcr.io/example/benchmarks-discourse/docker-lane-github-rolling-2:#{@upstream_sha}-#{target}", tag
    end
    metadata = tags.transform_values { { "containerimage.digest" => DIGEST } }
    write "overlay/image-metadata.json", JSON.generate(metadata)
    assert run_output(kase.check).success?
    assert_equal tags.size, File.readlines(@env.fetch("STUB_LOG")).size
    write "overlay/image-metadata.json", JSON.generate(metadata.except("test-release"))
    refute run_output(kase.check).success?
  end

  def test_standalone_bake_runs_the_published_image
    kase, command = prepare("euro-office")
    assert_includes command, "--set=standalone.tags=ghcr.io/example/benchmarks-euro-office/docker-lane-github-rolling-2:#{@upstream_sha}"
    write "overlay/image-metadata.json", JSON.generate("standalone" => { "containerimage.digest" => DIGEST })
    assert run_output(kase.check).success?
    assert_includes File.readlines(@env.fetch("STUB_LOG")).last, "@#{DIGEST}"
  end

  private
    def prepare(name)
      kase = @catalog.find_case("docker/#{name}")
      FileUtils.cp(File.join(kase.dir, ".boringcache.toml"), @root)
      assert run_output(kase.prepare.first).success?
      [kase, TomlRB.load_file(File.join(@root, ".boringcache.toml")).dig("adapters", "docker", "command")]
    end

    def run_output(command)
      Open3.capture2e(@env, "bash", "-c", command, chdir: @root).last
    end
end
