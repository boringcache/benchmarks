require "etc"
require "fileutils"
require "json"
require "open3"
require "time"
require "toml-rb"

module DockerImagePublication
  def self.prepare(package, env = ENV, revision_args = [])
    repository = env.fetch("GITHUB_REPOSITORY")
    scope = env.fetch("BENCH_SCOPE")
    raise "Invalid GitHub repository" unless repository.match?(%r{\A[a-z0-9-]+/[a-z0-9_.-]+\z})
    raise "Invalid benchmark scope" unless scope.match?(/\A[a-z0-9][a-z0-9_.-]*\z/)

    sha, status = Open3.capture2("git", "-C", "upstream", "rev-parse", "HEAD")
    raise "Could not resolve the upstream commit" unless status.success? && sha.strip.match?(/\A[0-9a-f]{40}\z/)

    revision = sha.strip
    image = "ghcr.io/#{repository}-#{package}/#{scope}:#{revision}"
    plan = TomlRB.load_file(".boringcache.toml")
    command = plan.fetch("adapters").fetch("docker").fetch("command")
    raise "The build must push its output image" unless command.include?("--push") && !command.include?("--load")

    FileUtils.mkdir_p("overlay")
    if command[2] == "bake"
      targets = command.drop(3).take_while { !it.start_with?("-") }
      raise "No Bake outputs specified" if targets.empty?
      tags = targets.to_h do |target|
        raise "Invalid Bake target" unless target.match?(/\A[a-z0-9-]+\z/)
        tag = targets.one? ? image : "#{image}-#{target}"
        command << "--set=#{target}.tags=#{tag}"
        [target, tag]
      end
      File.write("overlay/bake-images.json", JSON.generate(tags))
    else
      index = command.index("--tag") or raise "The build has no image tag"
      command[index + 1] = image
      File.write("overlay/image.txt", image + "\n")
    end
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
  end

  def self.image_tag
    File.read("overlay/image.txt").strip
  end

  def self.image_reference(image = image_tag, metadata = JSON.parse(File.read("overlay/image-metadata.json")))
    digest = metadata.fetch("containerimage.digest")
    raise "Invalid published image digest" unless digest.match?(/\Asha256:[0-9a-f]{64}\z/)

    "#{image.split(":").first}@#{digest}"
  end

  def self.verify(platform)
    if platform == "native"
      arch = { "x86_64" => "amd64", "aarch64" => "arm64", "arm64" => "arm64" }.fetch(Etc.uname[:machine])
      platform = "linux/#{arch}"
    end
    references = if File.file?("overlay/bake-images.json")
      metadata = JSON.parse(File.read("overlay/image-metadata.json"))
      JSON.parse(File.read("overlay/bake-images.json")).map do |target, tag|
        image_reference(tag, metadata.fetch(target))
      end
    else
      [image_reference]
    end
    references.each { verify_reference(it, platform) }
    File.write("overlay/image-reference.txt", references.first + "\n") if references.one?
    File.write("overlay/image-platform.txt", platform + "\n")
  end

  def self.verify_reference(reference, platform)
    output, status = Open3.capture2("docker", "buildx", "imagetools", "inspect", "--format", "{{json .Image}}", reference)
    raise "Could not inspect the published image" unless status.success?

    actual = JSON.parse(output).values_at("os", "architecture").join("/")
    raise "Published image is #{actual}. Expected #{platform}." unless actual == platform

    puts "Verified #{platform} image #{reference}"
  end
end

if $PROGRAM_NAME == __FILE__
  case ARGV.fetch(0)
  when "prepare" then DockerImagePublication.prepare(ARGV.fetch(1), ENV, ARGV.drop(2))
  when "check" then DockerImagePublication.verify(ARGV.fetch(1))
  else raise "Expected prepare or check"
  end
end
