require "rbconfig"
require File.join(ENV.fetch("BENCH_ROOT"), "tools/docker/shared/image-publication")

arch = { "x86_64" => "amd64", "aarch64" => "arm64", "arm64" => "arm64" }.fetch(RbConfig::CONFIG.fetch("host_cpu"))
platform = "linux/#{arch}"

case ARGV.fetch(0)
when "prepare"
  plan = TomlRB.load_file(".boringcache.toml")
  command = plan.fetch("adapters").fetch("docker").fetch("command")
  position = command.index("--platform") or abort "No Docker platform argument"
  command[position + 1] = platform
  File.write(".boringcache.toml", TomlRB.dump(plan))
  DockerImagePublication.prepare("activepieces")
when "check"
  DockerImagePublication.verify(platform)
else
  abort "Expected prepare or check"
end
