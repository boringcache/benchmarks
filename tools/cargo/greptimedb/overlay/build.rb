require "json"
require "open3"
require "shellwords"

def locate(*command)
  output, status = Open3.capture2e(*command)
  abort output unless status.success?
  output.strip
end

docker = JSON.parse(File.read("overlay/dev-builder.json"))
image = docker.pop
broker = ENV.fetch("BORINGCACHE_CI_BROKER_FILE")
trace = ENV.fetch("BORINGCACHE_OBSERVABILITY_JSONL_PATH")
cli = locate("which", "boringcache")
compiler_cache = locate("mise", "which", "sccache")
options = [
  "--rm",
  "--mount", "type=bind,src=#{cli},dst=/usr/local/bin/boringcache,readonly",
  "--mount", "type=bind,src=#{compiler_cache},dst=/usr/local/bin/sccache,readonly",
  "--mount", "type=bind,src=#{File.dirname(broker)},dst=/run/boringcache-ci,readonly",
  "--mount", "type=bind,src=#{File.dirname(trace)},dst=/benchmark-results",
  "--env", "BORINGCACHE_CI_BROKER_FILE=/run/boringcache-ci/#{File.basename(broker)}",
  "--env", "BORINGCACHE_OBSERVABILITY_JSONL_PATH=/benchmark-results/#{File.basename(trace)}",
  "--env", "BORINGCACHE_ARCHIVE_SELECTIVE_READS",
  "--env", "GIT_CONFIG_COUNT=1",
  "--env", "GIT_CONFIG_KEY_0=safe.directory",
  "--env", "GIT_CONFIG_VALUE_0=/greptimedb",
]
command = Shellwords.split(ENV.fetch("BENCH_BORINGCACHE"))
system(*docker, *options, image, *command) or exit($?.exitstatus || 1)

paths = ["cargo-registry", "cargo-git", "upstream/target", trace].select { |path| File.exist?(path) }
exec "sudo", "-n", "chown", "-hR", "--", "#{Process.uid}:#{Process.gid}", *paths
