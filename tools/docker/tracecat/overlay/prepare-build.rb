require File.join(ENV.fetch("BENCH_ROOT"), "tools/docker/shared/image-publication")

def upstream_git(*args)
  result, status = Open3.capture2("git", "-C", "upstream", *args)
  abort "git #{args.first} failed" unless status.success?
  result
end

revision = upstream_git("rev-parse", "HEAD").strip
time = upstream_git("show", "-s", "--format=%ct").strip
version = File.read("upstream/tracecat/__init__.py")[/^__version__ = "([^"]+)"$/, 1]
abort "Could not read the Tracecat application version" unless version
build_version = "#{version}+#{Time.at(Integer(time)).utc.strftime('%Y%m%d%H%M%S')}.#{revision[0, 7]}"

registry_file = "upstream/packages/tracecat-registry/tracecat_registry/__init__.py"
registry = File.read(registry_file)
registry_version = registry[/^__pep440_version__ = "([^"]+)"$/, 1]
abort "Could not read the Tracecat registry version" unless registry_version
if registry_version.match?(/\A\d+\.\d+\.\d+\z/)
  upstream_git("fetch", "--quiet", "--depth=100", "origin", revision)
  same_second = upstream_git("log", "--skip=1", "-n", "99", "--format=%ct").lines.count { |value| value.strip == time }
  abort "Too many commits share the Tracecat revision timestamp" if same_second >= 99
  suffix = format(".post%s%02d%07d", time, same_second, revision[0, 5].to_i(16))
  version_lines = /^(__version__|__pep440_version__) = "([^"]+)"$/
  abort "Expected two Tracecat registry version lines" unless registry.scan(version_lines).size == 2
  File.write(registry_file, registry.gsub(version_lines) { "#{$1} = \"#{$2}#{suffix}\"" })
end

DockerImagePublication.prepare("tracecat", ENV, ["TRACECAT__BUILD_COMMIT", "TRACECAT__BUILD_TIME=iso"])
plan = TomlRB.load_file(".boringcache.toml")
plan.fetch("adapters").fetch("docker").fetch("command").insert(-2, "--build-arg", "TRACECAT__BUILD_VERSION=#{build_version}")
File.write(".boringcache.toml", TomlRB.dump(plan))
