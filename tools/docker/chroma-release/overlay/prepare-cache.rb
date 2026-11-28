require File.join(ENV.fetch("BENCH_ROOT"), "tools/docker/shared/cache-overlay")

CacheOverlay.apply("upstream/rust/Dockerfile") do |dockerfile|
  install = File.read(File.join(ENV.fetch("BENCH_ROOT"), "tools/docker/shared/install-sccache.Dockerfile"))
  dockerfile.replace(/^FROM rust:\S+ AS chef$/, "\\0\n\n#{install.rstrip}")
end
