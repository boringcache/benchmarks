require File.join(ENV.fetch("BENCH_ROOT"), "tools/docker/shared/cache-overlay")

CacheOverlay.apply("upstream/Dockerfile") do |dockerfile|
  mounts = [
    "--mount=type=cache,id=meili-cargo-registry,target=/usr/local/cargo/registry,sharing=locked",
    "--mount=type=cache,id=meili-cargo-git,target=/usr/local/cargo/git,sharing=locked",
    "--mount=type=cache,id=meili-target,target=/target,sharing=locked",
  ].join(" ")
  dockerfile.replace(/^RUN\s+set -eux;/, "RUN #{mounts} set -eux;")
  dockerfile.replace(/^(\s+cargo build --release -p meilisearch -p meilitool \$\{EXTRA_ARGS\})$/, "\\1 && \\\n        mkdir -p /build-output && cp /target/release/meilisearch /target/release/meilitool /build-output/")
  %w[meilisearch meilitool].each do |binary|
    dockerfile.replace(%r{--from=compiler /target/release/#{binary} /bin/#{binary}}, "--from=compiler /build-output/#{binary} /bin/#{binary}")
  end
end
