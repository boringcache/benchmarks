require_relative "test_helper"
require_relative "../../tools/docker/shared/image-publication"
require_relative "../../tools/docker/shared/posthog/image-replay"

class PosthogPublishTest < Minitest::Test
  include BenchFixture

  def test_runner_and_remote_plans_push_the_same_amd64_output
    plans = %w[plus plus-remote].map do |profile|
      TomlRB.load_file(File.join(Bench::ROOT, "tools/docker/posthog-runners", profile, ".boringcache.toml"))
    end
    commands = plans.map { |plan| plan.dig("adapters", "docker", "command") }
    assert_equal commands.first, commands.last
    command = commands.first
    assert_includes command.each_cons(2).to_a, ["--platform", "linux/amd64"]
    assert_includes command.each_cons(2).to_a, ["--metadata-file", "overlay/image-metadata.json"]
    assert_includes command, "--push"
    refute_includes command, "--load"

    write ".boringcache.toml", TomlRB.dump(plans.first)
    FileUtils.mkdir_p(File.join(@root, "overlay"))
    Dir.chdir(@root) do
      DockerImagePublication.prepare("posthog-runners",
        "GITHUB_REPOSITORY" => "example/benchmarks", "BENCH_SCOPE" => "docker-posthog-runners-hetzner-github-rolling-4")
      image = "ghcr.io/example/benchmarks-posthog-runners/docker-posthog-runners-hetzner-github-rolling-4:#{@upstream_sha}"
      assert_equal image, DockerImagePublication.image_tag
      prepared = TomlRB.load_file(".boringcache.toml").dig("adapters", "docker", "command")
      assert_includes prepared.each_cons(2).to_a, ["--tag", image]
    end
  end

  def test_verifies_the_registry_digest_and_rejects_the_wrong_platform
    image = "ghcr.io/example/benchmarks-posthog-runners/hetzner"
    digest = "sha256:#{'a' * 64}"
    write "overlay/image.txt", "#{image}:tag\n"
    write "overlay/image-metadata.json", JSON.generate("containerimage.digest" => digest)
    write "bin/docker", <<~'SH'
      #!/usr/bin/env bash
      printf '%s\n' "$@" > "$STUB_LOG"
      cat overlay/config.json
    SH
    File.chmod(0o755, File.join(@root, "bin/docker"))

    with_fixture_env do
      Dir.chdir(@root) do
        write "overlay/config.json", JSON.generate("os" => "linux", "architecture" => "amd64")
        output, = capture_io { DockerImagePublication.verify("linux/amd64") }
        assert_includes output, "#{image}@#{digest}"
        assert_equal ["buildx", "imagetools", "inspect", "--format", "{{json .Image}}", "#{image}@#{digest}"],
          File.readlines(ENV.fetch("STUB_LOG"), chomp: true)

        write "overlay/config.json", JSON.generate("os" => "linux", "architecture" => "arm64")
        assert_raises(RuntimeError) { DockerImagePublication.verify("linux/amd64") }
      end
    end
  end

  def test_sets_langfuse_build_ids_to_the_checked_out_revision
    plan = TomlRB.load_file(File.join(Bench::ROOT, "tools/docker/langfuse-release/.boringcache.toml"))
    write ".boringcache.toml", TomlRB.dump(plan)

    Dir.chdir(@root) do
      DockerImagePublication.prepare("langfuse-release",
        { "GITHUB_REPOSITORY" => "example/benchmarks", "BENCH_SCOPE" => "langfuse-arm64" },
        %w[BUILD_ID NEXT_PUBLIC_BUILD_ID])
      command = TomlRB.load_file(".boringcache.toml").dig("adapters", "docker", "command")
      assert_equal ["--build-arg", "BUILD_ID=#{@upstream_sha}", "--build-arg", "NEXT_PUBLIC_BUILD_ID=#{@upstream_sha}", "upstream"], command.last(5)
      assert_equal "ghcr.io/example/benchmarks-langfuse-release/langfuse-arm64:#{@upstream_sha}", DockerImagePublication.image_tag
    end
  end

  def test_verifies_both_architectures_in_the_published_index
    image = "ghcr.io/example/benchmarks-posthog-images/posthog-pr-image"
    digest = "sha256:#{'a' * 64}"
    write "overlay/image.txt", "#{image}:tag\n"
    write "overlay/image-metadata.json", JSON.generate("containerimage.digest" => digest)
    write "bin/docker", <<~'SH'
      #!/usr/bin/env bash
      printf '%s\n' "$@" > "$STUB_LOG"
      cat overlay/index.json
    SH
    File.chmod(0o755, File.join(@root, "bin/docker"))

    with_fixture_env do
      Dir.chdir(@root) do
        manifests = %w[amd64 arm64 unknown].map { { "platform" => { "os" => "linux", "architecture" => it } } }
        write "overlay/index.json", JSON.generate("manifests" => manifests)
        output, = capture_io { DockerImagePublication.verify("linux/amd64,linux/arm64") }
        assert_includes output, "Verified linux/amd64 image #{image}@#{digest}"
        assert_includes output, "Verified linux/arm64 image #{image}@#{digest}"
        assert_equal ["buildx", "imagetools", "inspect", "--raw", "#{image}@#{digest}"], File.readlines(ENV.fetch("STUB_LOG"), chomp: true)

        write "overlay/index.json", JSON.generate("manifests" => [manifests.first])
        assert_match(/missing linux\/arm64/, assert_raises(RuntimeError) { DockerImagePublication.verify("linux/amd64,linux/arm64") }.message)
      end
    end
  end

  def test_pr_dagster_builds_from_the_same_commit_and_does_not_push
    case_name = "posthog-pr-dagster"
    copy_replay_plan(case_name)
    digest = "sha256:#{'b' * 64}"
    write "bin/docker", <<~SH
      #!/usr/bin/env bash
      printf '%s\\n' "$@" > "$STUB_LOG"
      echo '#{digest}'
    SH
    File.chmod(0o755, File.join(@root, "bin/docker"))

    with_fixture_env do
      Dir.chdir(@root) do
        PostHogImageReplay.prepare(replay_env(case_name))
        base = "ghcr.io/example/benchmarks-posthog-images/docker-posthog-pr-image-posthog-images-123"
        assert_equal "#{base}:#{@upstream_sha}", File.readlines(ENV.fetch("STUB_LOG"), chomp: true).last
        command = TomlRB.load_file(".boringcache.toml").dig("adapters", "docker", "command")
        assert_includes command.each_cons(2).to_a, ["--output", "type=cacheonly"]
        assert_equal ["--build-arg", "BASE_IMAGE=#{base}@#{digest}", "upstream"], command.last(3)
        refute_includes command, "--push"
      end
    end
  end

  def test_cd_image_uses_the_pinned_sbom_setting_from_its_upstream_commit
    case_name = "posthog-cd-image"
    copy_replay_plan(case_name)
    scanner = "generator=docker/buildkit-syft-scanner:1.12.1@sha256:#{'c' * 64}"
    write "upstream/.github/workflows/container-images-cd.yml", "          sbom: #{scanner}\n"

    Dir.chdir(@root) do
      PostHogImageReplay.prepare(replay_env(case_name))
      command = TomlRB.load_file(".boringcache.toml").dig("adapters", "docker", "command")
      assert_includes command.each_cons(2).to_a, ["--build-arg", "COMMIT_HASH=#{@upstream_sha}"]
      assert_includes command.each_cons(2).to_a, ["--build-arg", "POSTHOG_RELEASE_ID="]
      assert_equal ["--attest", "type=sbom,#{scanner}", "upstream"], command.last(3)
    end
  end

  private

  def copy_replay_plan(case_name)
    write ".boringcache.toml", File.read(File.join(Bench::ROOT, "tools/docker", case_name, ".boringcache.toml"))
  end

  def replay_env(case_name)
    { "BENCH_CASE" => "docker/#{case_name}", "BENCH_SCOPE" => "docker-#{case_name}-posthog-images-123", "GITHUB_REPOSITORY" => "example/benchmarks" }
  end
end
