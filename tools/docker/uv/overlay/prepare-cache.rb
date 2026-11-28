require File.join(ENV.fetch("BENCH_ROOT"), "tools/docker/shared/cache-overlay")

CacheOverlay.apply("upstream/Dockerfile") do |dockerfile|
  mounts = [
    "--mount=type=cache,id=uv-cargo-registry,target=/root/.cargo/registry,sharing=locked",
    "--mount=type=cache,id=uv-cargo-git,target=/root/.cargo/git,sharing=locked",
  ].join(" ")
  dockerfile.replace(/^RUN cargo install \\/, "RUN #{mounts} cargo install \\")
  target = "--mount=type=cache,id=uv-target,target=/root/target,sharing=locked"
  dockerfile.replace(/^RUN (case "\$\{TARGETPLATFORM\}" in \\)/, "RUN #{mounts} #{target} \\1")
  dockerfile.replace(/--release\nRUN cp target\//, "--release && \\\n  cp target/")
end
