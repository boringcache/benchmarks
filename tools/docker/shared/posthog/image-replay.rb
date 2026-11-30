require_relative "../image-publication"
require_relative "replay-plus"

module PostHogImageReplay
  PLATFORMS = "linux/amd64,linux/arm64"
  PACKAGE = "posthog-images"
  DAGSTER_BASES = {
    "posthog-pr-dagster" => "posthog-pr-image",
    "posthog-cd-dagster" => "posthog-cd-image"
  }.freeze

  def self.prepare(env = ENV)
    image_case = env.fetch("BENCH_CASE").delete_prefix("docker/")
    parent = DAGSTER_BASES[image_case]
    cache_only = image_case == "posthog-pr-dagster"

    DockerImagePublication.prepare(PACKAGE, env, parent ? [] : ["COMMIT_HASH"]) unless cache_only
    plan = TomlRB.load_file(".boringcache.toml")
    adapter = plan.fetch("adapters").fetch("docker")
    command = adapter.fetch("command")
    PostHogReplayPlus.prepare(command) if Array(adapter["tool-cache"]).any? { it.start_with?("turbo:") }
    if env["BENCH_LANE"] == "boringcache-docker-plus-luxor-8x32"
      plan.fetch("remotes").fetch("luxor").fetch("worker")["binary"] = env.fetch("POSTHOG_LUXOR_WORKER")
    end
    if parent
      command.insert(-2, "--build-arg", "BASE_IMAGE=#{base_image(image_case, parent, env)}")
    end
    if image_case == "posthog-cd-image"
      command.insert(-2, "--build-arg", "POSTHOG_RELEASE_ID=")
      workflow = File.read("upstream/.github/workflows/container-images-cd.yml")
      if (sbom = workflow[/^\s+sbom:\s+(generator=docker\/buildkit-syft-scanner:[a-z0-9.]+@sha256:[a-f0-9]{64})\s*$/, 1])
        command.insert(-2, "--attest", "type=sbom,#{sbom}")
      end
    end
    File.write(".boringcache.toml", TomlRB.dump(plan))
    FileUtils.mkdir_p("overlay")
  end

  def self.base_image(image_case, parent, env)
    prefix = "docker-#{image_case}-"
    scope = env.fetch("BENCH_SCOPE")
    raise "Invalid Dagster cache scope" unless scope.start_with?(prefix)

    parent_scope = "docker-#{parent}-#{scope.delete_prefix(prefix)}"
    sha, status = Open3.capture2("git", "-C", "upstream", "rev-parse", "HEAD")
    raise "Could not resolve PostHog commit" unless status.success? && sha.strip.match?(/\A[a-f0-9]{40}\z/)

    tag = DockerImagePublication.image_for(PACKAGE, env.fetch("GITHUB_REPOSITORY"), parent_scope, sha.strip)
    digest, status = Open3.capture2("docker", "buildx", "imagetools", "inspect", "--format", "{{.Manifest.Digest}}", tag)
    raise "Could not resolve the same-commit PostHog image #{tag}" unless status.success? && digest.strip.match?(/\Asha256:[a-f0-9]{64}\z/)

    "#{tag.split(':', 2).first}@#{digest.strip}"
  end

  def self.check(env = ENV)
    if env.fetch("BENCH_CASE") == "docker/posthog-pr-dagster"
      metadata = JSON.parse(File.read("overlay/image-metadata.json"))
      raise "BuildKit did not record the Dagster solve" if metadata.fetch("buildx.build.ref").empty?
    else
      DockerImagePublication.verify(PLATFORMS)
      metadata_path = "overlay/image-metadata.json"
      metadata = JSON.parse(File.read(metadata_path))
      metadata["benchmark.verified-image-platforms"] = PLATFORMS
      File.write(metadata_path, JSON.generate(metadata))
    end
  end
end

if $PROGRAM_NAME == __FILE__
  case ARGV.fetch(0)
  when "prepare" then PostHogImageReplay.prepare
  when "check" then PostHogImageReplay.check
  else raise "Expected prepare or check"
  end
end
