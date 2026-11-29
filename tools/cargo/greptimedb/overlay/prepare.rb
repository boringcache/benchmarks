require "fileutils"
require "json"
require "open3"
require "shellwords"
require "toml-rb"

def make_recipe(*arguments)
  output, status = Open3.capture2e("make", "--no-print-directory", "-n", *arguments, chdir: "upstream")
  abort output unless status.success?
  Shellwords.split(output.gsub(/\\\n/, ""))
end

outer = make_recipe("build-by-dev-builder", "CARGO_PROFILE=nightly", "FEATURES=servers/dashboard", "BASE_IMAGE=ubuntu")
inner = outer.index("make")
abort "Expected the upstream Docker dev-builder to run make build" unless
  outer.first(2) == %w[docker run] && inner && outer[inner + 1] == "build"

plan = TomlRB.load_file(".boringcache.toml").fetch("adapters").fetch("cargo")
abort "The native Cargo plan must match the upstream build recipe" unless
  make_recipe(*outer.drop(inner + 1)) == plan.fetch("command")

abort "The upstream checkout already has a BoringCache plan" if File.exist?("upstream/.boringcache.toml")
FileUtils.cp(".boringcache.toml", "upstream/.boringcache.toml")
File.open("upstream/.git/info/exclude", "a") { |file| file.puts "/.boringcache.toml" }
File.write("overlay/dev-builder.json", JSON.generate(outer.take(inner)))
