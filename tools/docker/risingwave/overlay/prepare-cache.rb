require File.join(ENV.fetch("BENCH_ROOT"), "tools/docker/shared/cache-overlay")

CacheOverlay.apply("upstream/docker/Dockerfile") do |dockerfile|
  install = File.read(File.join(ENV.fetch("BENCH_ROOT"), "tools/docker/shared/install-sccache.Dockerfile"))
  dockerfile.replace(/^FROM rust-base AS rust-builder$/, "\\0\n\n#{install.rstrip}")
  dockerfile.replace(%r{^RUN (cargo fetch &&|bash docker/build-with-dashboard\.sh)}, "RUN --mount=type=cache,id=risingwave-cargo-registry,target=/root/.cargo/registry,sharing=locked --mount=type=cache,id=risingwave-cargo-git,target=/root/.cargo/git,sharing=locked \\1")
end
