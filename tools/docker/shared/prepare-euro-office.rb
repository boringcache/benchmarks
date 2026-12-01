require "json"
require "open3"
require "fileutils"
require "toml-rb"
require_relative "euro-office-cache"

FileUtils.mkdir_p("overlay")

version = File.read("upstream/VERSION").strip
match = /\A(\d+\.\d+\.\d+)(?:-(.+))?\z/.match(version) or abort "Unsupported VERSION: #{version.inspect}"
suffix = match[2]
number = if suffix&.match?(/\A[1-9]\d*\z/)
  suffix
elsif suffix
  "0~#{suffix}"
else
  "dev.1"
end
stamp, status = Open3.capture2("git", "-C", "upstream", "show", "-s", "--format=%cs", "HEAD")
abort "Cannot read source commit date" unless status.success?
args = { "PRODUCT_VERSION" => match[1], "BUILD_NUMBER" => number, "OS_UPDATE_STAMP" => stamp.strip }
File.write("overlay/version.json", JSON.pretty_generate("target" => { "_common" => { "args" => args } }))

output, status = Open3.capture2(
  "docker", "buildx", "bake",
  "--file", "upstream/build/docker-bake.hcl",
  "--file", "overlay/version.json",
  "--set=*.context=upstream",
  "--set=*.tags=",
  "--set=standalone.tags=euro-office-benchmark:local",
  "--set=standalone.output=type=docker",
  "--print", "standalone",
)
abort "Cannot resolve standalone Bake targets" unless status.success?
definition = JSON.parse(output)
definition.fetch("target").each_value do |target|
  target.delete("cache-from")
  target.delete("cache-to")
end
plan = TomlRB.load_file(".boringcache.toml").fetch("adapters").fetch("docker")
tool_cache = Array(plan["tool-cache"]).any?
if tool_cache
  local_cache = ENV["EURO_OFFICE_LOCAL_CCACHE"] == "1"
  third_party = EuroOfficeCache.third_party_key("upstream/core")
end

targets = tool_cache ? { "core" => :core, "core-wasm" => :wasm } : { "core-wasm" => :wasm }
targets.each do |name, method|
  target = definition.fetch("target").fetch(name)
  path = File.join(target.fetch("context"), target.fetch("dockerfile"))
  source = File.read(path)
  dockerfile = method == :wasm ? EuroOfficeCache.wasm_dependencies(source) : source
  dockerfile = EuroOfficeCache.public_send(method, dockerfile, third_party:, local_cache:) if tool_cache
  next if dockerfile == source

  File.write("overlay/#{name}.Dockerfile", dockerfile)
  target["dockerfile"] = "../overlay/#{name}.Dockerfile"
end

if tool_cache
  system("bash", File.join(ENV.fetch("BENCH_ROOT"), "tools/docker/shared/stage-ccache-binary.sh"), "upstream/bench-ccache", exception: true)
end
File.write("overlay/build.json", JSON.pretty_generate(definition))
