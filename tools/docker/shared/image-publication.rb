require "fileutils"
require "json"
require "open3"
require "time"
require "toml-rb"

module DockerImagePublication
  def self.prepare(package, env = ENV, revision_args = [])
    sha, status = Open3.capture2("git", "-C", "upstream", "rev-parse", "HEAD")
    raise "Could not resolve the upstream commit" unless status.success? && sha.strip.match?(/\A[0-9a-f]{40}\z/)

    revision = sha.strip
    image = image_for(package, env.fetch("GITHUB_REPOSITORY"), env.fetch("BENCH_SCOPE"), revision)
    plan = TomlRB.load_file(".boringcache.toml")
    command = plan.fetch("adapters").fetch("docker").fetch("command")
    index = command.index("--tag") or raise "The build has no image tag"
    raise "The build must push its output image" unless command.include?("--push") && !command.include?("--load")

    command[index + 1] = image
    args = revision_args.flat_map do |entry|
      name, field = entry.split("=", 2)
      raise "Invalid revision build argument" unless name.match?(/\A[A-Z][A-Z0-9_]*\z/)

      value = case field
      when nil then revision
      when "epoch", "iso"
        timestamp, result = Open3.capture2("git", "-C", "upstream", "show", "-s", "--format=%ct", revision)
        raise "Could not resolve the upstream commit timestamp" unless result.success? && timestamp.strip.match?(/\A[0-9]+\z/)

        field == "iso" ? Time.at(timestamp.to_i).utc.iso8601 : timestamp.strip
      else raise "Unknown revision build argument source #{field.inspect}"
      end
      ["--build-arg", "#{name}=#{value}"]
    end
    command.insert(command.length - 1, *args)
    File.write(".boringcache.toml", TomlRB.dump(plan))
    FileUtils.mkdir_p("overlay")
    File.write("overlay/image.txt", image + "\n")
  end

  def self.image_for(package, repository, scope, revision)
    raise "Invalid GitHub repository" unless repository.match?(%r{\A[a-z0-9-]+/[a-z0-9_.-]+\z})
    raise "Invalid benchmark scope" unless scope.match?(/\A[a-z0-9][a-z0-9_.-]*\z/)

    "ghcr.io/#{repository}-#{package}/#{scope}:#{revision}"
  end

  def self.image_tag
    File.read("overlay/image.txt").strip
  end

  def self.image_reference(image = image_tag)
    digest = JSON.parse(File.read("overlay/image-metadata.json")).fetch("containerimage.digest")
    raise "Invalid published image digest" unless digest.match?(/\Asha256:[0-9a-f]{64}\z/)

    "#{image.split(":").first}@#{digest}"
  end

  def self.verify(platform)
    reference = image_reference
    return verify_manifest(reference, platform.split(",")) if platform.include?(",")

    output, status = Open3.capture2("docker", "buildx", "imagetools", "inspect", "--format", "{{json .Image}}", reference)
    raise "Could not inspect the published image" unless status.success?

    actual = JSON.parse(output).values_at("os", "architecture").join("/")
    raise "Published image is #{actual}. Expected #{platform}." unless actual == platform

    puts "Verified #{platform} image #{reference}"
  end

  def self.verify_manifest(reference, platforms)
    output, status = Open3.capture2("docker", "buildx", "imagetools", "inspect", "--raw", reference)
    raise "Could not inspect the published image index" unless status.success?

    actual = JSON.parse(output).fetch("manifests", []).filter_map do |manifest|
      manifest["platform"]&.values_at("os", "architecture")&.join("/")
    end
    missing = platforms - actual
    raise "Published image is missing #{missing.join(', ')}" unless missing.empty?

    platforms.each { |platform| puts "Verified #{platform} image #{reference}" }
  end

  private_class_method :verify_manifest
end

if $PROGRAM_NAME == __FILE__
  case ARGV.fetch(0)
  when "prepare" then DockerImagePublication.prepare(ARGV.fetch(1), ENV, ARGV.drop(2))
  when "check" then DockerImagePublication.verify(ARGV.fetch(1))
  else raise "Expected prepare or check"
  end
end
