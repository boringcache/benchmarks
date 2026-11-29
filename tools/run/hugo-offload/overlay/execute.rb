require "shellwords"
require "toml-rb"

image = ENV.fetch("BENCH_BASE_IMAGE")
workload = TomlRB.load_file(".boringcache.toml").fetch("profiles").fetch("build").fetch("command")
argv = if ENV["BENCH_BORINGCACHE"]
  [*Shellwords.split(ENV.fetch("BENCH_BORINGCACHE")), "--image", image]
else
  ["docker", "run", "--rm", "--platform", "linux/amd64", "--mount", "type=bind,src=#{Dir.pwd},target=/src,readonly",
   "--workdir", "/src", image, *workload]
end
passed = false
IO.popen(argv, err: [:child, :out]) do |output|
  output.each_line do |line|
    print line
    passed ||= line.match?(/\bok\s+github\.com\/gohugoio\/hugo\/common\/paths\s/)
  end
end
exit($?.exitstatus || 1) unless $?.success?
abort "Hugo's common/paths test did not report a pass" unless passed
File.write("../overlay/test-passed", "passed\n")
