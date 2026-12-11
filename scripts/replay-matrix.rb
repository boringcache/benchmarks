require "json"
require "toml-rb"

step = Integer(ARGV.fetch(0))
abort "Replay step must be between 0 and 3" unless (0..3).cover?(step)

matrix = JSON.parse($stdin.read)
abort "No replay jobs matched" if matrix.empty?

matrix.each do |entry|
  kase = entry.fetch("case")
  abort "Invalid Docker replay case" unless kase.match?(%r{\Adocker/[a-z0-9-]+\z})
  path = File.join("tools", kase)
  config = TomlRB.load_file(File.join(path, "case.toml"))
  revisions = File.readlines(File.join(path, "replay-revisions.txt"), chomp: true)
  revisions << config.fetch("followup_sha")
  unless revisions.length == 4 && revisions.uniq == revisions &&
      revisions.all? { |sha| sha.match?(/\A[0-9a-f]{40}\z/) } && revisions.first == config.fetch("start_sha")
    abort "Invalid source sequence for #{kase}"
  end
  entry["sha"] = revisions.fetch(step)
  entry["step"] = step.to_s
  entry["continues"] = step.zero? ? "" : "true"
  entry["cache_scope"] = [entry.fetch("lane"), entry.fetch("runner"), "rolling", config.fetch("rolling_series")].join("-")
end

puts JSON.generate(matrix)
