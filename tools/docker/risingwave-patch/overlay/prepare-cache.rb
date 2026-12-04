root = ENV.fetch("BENCH_ROOT")
require File.join(root, "tools/docker/shared/cache-overlay")

CacheOverlay.apply("upstream/docker/Dockerfile") do |dockerfile|
  install = File.read(File.join(root, "tools/docker/shared/install-sccache.Dockerfile"))
  dockerfile.replace(/^ARG SCCACHE_VERSION=[^\n]+\n\n#[^\n]+\nRUN if [^\n]+\n    cargo install --locked [^\n]+\n  fi$/, install.rstrip)
  %w[flamegraph addr2line].each do |tool|
    dockerfile.replace(/^RUN cargo install #{tool}\b/, "RUN RUSTC_WRAPPER= cargo install #{tool}")
  end

  mounts = {
    "cargo-registry" => "/root/.cargo/registry",
    "cargo-git" => "/root/.cargo/git"
  }
  if ENV["RISINGWAVE_CARGO_TARGET_CACHE"] == "1"
    mounts["cargo-target"] = "/risingwave/target"
    %w[risingwave risingwave.dwp].each do |artifact|
      dockerfile.replace(%r{^  mv (/risingwave/target/\$\{CARGO_PROFILE\}/#{Regexp.escape(artifact)}) }, '  cp -p \1 ')
    end
    dockerfile.replace(/ && \\\n  cargo clean$/, "")

    build_script = CacheOverlay.new("upstream/docker/build-with-dashboard.sh")
    build_script.replace(/^cargo build "\$@"$/, <<~'BASH'.rstrip)
      if [[ ! -f src/prost/src/catalog.rs ]]; then
        cargo clean --profile "${CARGO_PROFILE}" -p risingwave_pb
      fi
      cargo build "$@"
    BASH
    build_script.write
  end

  local_sccache = ENV["BENCH_DOCKER_LOCAL_SCCACHE"] == "1"
  mounts["sccache"] = "/root/.cache/sccache" if local_sccache
  mount_args = mounts.map do |name, path|
    "--mount=type=cache,id=risingwave-patch-#{name},target=#{path},sharing=locked"
  end
  dockerfile.replace(/^RUN --mount=type=secret,id=aws_credentials,/, "RUN #{mount_args.join(" ")} --mount=type=secret,id=aws_credentials,")

  if local_sccache
    dockerfile.replace(/^  bash docker\/build-with-dashboard\.sh/, "  export RUSTC_WRAPPER=sccache SCCACHE_DIR=/root/.cache/sccache && \\\n\\0")
    dockerfile.replace(/^  mkdir -p \/risingwave\/bin &&/, "  sccache --show-stats && \\\n\\0")
  end
end
