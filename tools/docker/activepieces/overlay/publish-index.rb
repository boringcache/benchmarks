require "json"
require "open3"

PLATFORMS = { "depot-8" => "amd64", "depot-arm-8" => "arm64" }.freeze
DIGEST = /\Asha256:[0-9a-f]{64}\z/

def inspect_manifest(reference)
  output, status = Open3.capture2("docker", "buildx", "imagetools", "inspect", "--format", "{{json .Manifest}}", reference)
  abort "Could not inspect #{reference}" unless status.success?
  JSON.parse(output)
end

def linux_manifests(document)
  document.fetch("manifests", []).select { |entry| entry.dig("platform", "os") == "linux" }
end

repository = "ghcr.io/#{ENV.fetch('GITHUB_REPOSITORY')}-activepieces"
run = ENV.fetch("GITHUB_RUN_ID")
abort "Invalid GitHub run ID" unless run.match?(/\A\d+\z/)
rows = Dir.glob("index-inputs/**/*.json").map { |file| JSON.parse(File.read(file)) }
abort "Expected one verified build per native runner" unless rows.size == 2 && rows.map { |row| row["runner"] }.sort == PLATFORMS.keys.sort

sha = rows.first.fetch("sha")
abort "Invalid source SHA" unless sha.match?(/\A[0-9a-f]{40}\z/)
expected = {}
references = rows.map do |row|
  unless row["sha"] == sha && row["case"] == "activepieces" && row["exit_status"] == 0 &&
      row["output_ok"] == true && row.dig("provider_reported", "cache_session_summary", "buildkit")
    abort "Expected a verified BoringCache build at #{sha}"
  end
  architecture = PLATFORMS.fetch(row.fetch("runner"))
  image = row.fetch("observed").fetch("image_publication")
  tag = image.fetch("tag")
  digest = image.fetch("digest")
  abort "Invalid image tag or digest" unless tag.match?(%r{\A#{Regexp.escape(repository)}/[a-z0-9-]+:#{sha}\z}) && digest.match?(DIGEST)

  reference = "#{tag.delete_suffix(":#{sha}")}@#{digest}"
  manifest = inspect_manifest(reference)
  entries = linux_manifests(manifest)
  source = entries.empty? ? digest : entries.find { |entry| entry.dig("platform", "architecture") == architecture }&.fetch("digest")
  abort "Image has no verified #{architecture} manifest" unless source&.match?(DIGEST)
  expected[architecture] = source
  reference
end

tag = "#{repository}/staging-replay:#{sha}-#{run}"
started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
system("docker", "buildx", "imagetools", "create", "--tag", tag, *references, exception: true)
seconds = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
index = inspect_manifest(tag)
manifest_entries = linux_manifests(index)
actual = manifest_entries.to_h { |entry| [entry.dig("platform", "architecture"), entry.fetch("digest")] }
abort "Published index does not match both verified images" unless manifest_entries.size == 2 && actual == expected && index.fetch("digest").match?(DIGEST)

result = { sha:, run:, image: tag, digest: index.fetch("digest"), platform_digests: actual, publication_seconds: seconds.round(3) }
File.write("activepieces-index.json", JSON.pretty_generate(result) + "\n")
puts JSON.pretty_generate(result)
