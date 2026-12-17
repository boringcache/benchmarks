require "fileutils"
require "json"
require "open3"
require "shellwords"
require "toml-rb"

def make_recipe(*arguments)
  checkout = File.expand_path("upstream")
  output, status = Open3.capture2e({ "PWD" => checkout }, "make", "--no-print-directory", "-n", *arguments, chdir: checkout)
  abort output unless status.success?
  Shellwords.split(output.gsub(/\\\n/, ""))
end

outer = make_recipe("build-by-dev-builder", "CARGO_PROFILE=nightly", "FEATURES=servers/dashboard", "BASE_IMAGE=ubuntu")
inner = outer.index("make")
abort "Expected the upstream Docker dev-builder to run make build" unless
  outer.first(2) == %w[docker run] && inner && outer[inner + 1] == "build"

docker = outer.take(inner)
checkout_mount = "#{File.expand_path("upstream")}:/greptimedb"
abort "The dev-builder must mount the upstream checkout at /greptimedb" unless docker.each_cons(2).include?(["-v", checkout_mount])

plan = TomlRB.load_file(".boringcache.toml").fetch("adapters").fetch("cargo")
abort "The native Cargo plan must match the upstream build recipe" unless
  make_recipe(*outer.drop(inner + 1)) == plan.fetch("command")

abort "The upstream checkout already has a BoringCache plan" if File.exist?("upstream/.boringcache.toml")
File.write("overlay/command.json", JSON.generate(plan.fetch("command")))
FileUtils.cp(".boringcache.toml", "upstream/.boringcache.toml") unless ENV["BENCH_LANE"] == "boringcache-automatic"
File.open("upstream/.git/info/exclude", "a") { |file| file.puts "/.boringcache.toml" }
File.write("overlay/dev-builder.json", JSON.generate(docker))
