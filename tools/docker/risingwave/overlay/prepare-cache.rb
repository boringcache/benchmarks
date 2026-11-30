require File.join(ENV.fetch("BENCH_ROOT"), "tools/docker/shared/cache-overlay")

phase = ENV["BENCH_PHASE"]
extended = ENV["RISINGWAVE_EXTENDED_MOUNTS"] == "1"
rebuild = %w[cold warm].include?(phase)

CacheOverlay.apply("upstream/docker/Dockerfile") do |dockerfile|
  install = File.read(File.join(ENV.fetch("BENCH_ROOT"), "tools/docker/shared/install-sccache.Dockerfile"))
  dockerfile.replace(/^COPY rust-toolchain rust-toolchain$/, "#{install.rstrip}\n\n\\0")
  mounts = {
    "cargo-registry" => "/root/.cargo/registry",
    "cargo-git" => "/root/.cargo/git"
  }
  if extended
    mounts.merge!(
      "cargo-target" => "/risingwave/target",
      "pnpm-store" => "/var/cache/pnpm",
      "next-cache" => "/risingwave/dashboard/.next/cache"
    )
    dockerfile.replace(%r{^  mv (/risingwave/target/[^\n]+/risingwave) }, '  cp \1 ')
    dockerfile.replace(%r{^  mv (/risingwave/target/[^\n]+/risingwave\.dwp) }, '  cp \1 ')
    dockerfile.replace(/^  cargo clean$/, "  du -sh /risingwave/target")
    script = "upstream/docker/build-with-dashboard.sh"
    body = File.read(script)
    install_dashboard = "pnpm install --frozen-lockfile"
    compile_rust = 'cargo build "$@"'
    abort "#{script}: expected one pnpm install and one Cargo build" unless body.scan(install_dashboard).size == 1 && body.scan(compile_rust).size == 1

    regenerate_protobuf = <<~'BASH'
      if [[ ! -f src/prost/src/catalog.rs ]]; then
        cargo clean --profile "${CARGO_PROFILE}" -p risingwave_pb
      fi
    BASH
    File.write(script, body.sub(install_dashboard, "#{install_dashboard} --store-dir /var/cache/pnpm")
      .sub(compile_rust, regenerate_protobuf + compile_rust))
  end
  mount_args = mounts.map { |id, target| "--mount=type=cache,id=risingwave-#{id},target=#{target},sharing=locked" }.join(" ")
  dockerfile.replace(%r{^RUN (cargo fetch &&|bash docker/build-with-dashboard\.sh)}, "RUN #{mount_args} \\1")

  if rebuild
    dockerfile.replace(/^RUN .*bash docker\/build-with-dashboard\.sh.*$/, "ARG RISINGWAVE_BENCHMARK_PHASE\n\\0")
    dockerfile.replace(/^RUN \.\/build-debezium\.sh/, "ARG RISINGWAVE_BENCHMARK_PHASE\n\\0")
    dockerfile.replace(/^COPY proto \/risingwave\/proto\/$/, "\\0\nRUN rm -f debezium/.git && git init -q debezium")
  end

  if extended
    maven = "--mount=type=cache,id=risingwave-maven-repository,target=/root/.m2/repository,sharing=locked"
    dockerfile.replace(/^RUN mvn dependency:go-offline/, "RUN #{maven} mvn dependency:go-offline")
    dockerfile.replace(/^RUN \.\/build-debezium\.sh/, "RUN #{maven} ./build-debezium.sh")
  end

  if rebuild
    plan = TomlRB.load_file(".boringcache.toml")
    docker = plan.fetch("adapters").fetch("docker")
    if phase == "warm" && (seed = ENV["RISINGWAVE_CACHE_SEED"])
      current_run = ENV.fetch("BENCH_RUN_ID")
      abort "Invalid cache seed for #{current_run}" unless seed.match?(/\A[0-9]+\z/) && seed != current_run
      docker["tag"] = docker.fetch("tag").delete_suffix("-#{current_run}") + "-#{seed}"
      docker["tool-cache"] = docker.fetch("tool-cache").map { |tag| tag.delete_suffix("-#{current_run}") + "-#{seed}" }
      puts "Restoring RisingWave cache from run #{seed}"
    end
    command = docker.fetch("command")
    command.insert(command.length - 1, "--build-arg", "RISINGWAVE_BENCHMARK_PHASE=#{phase}")
    File.write(".boringcache.toml", TomlRB.dump(plan))
  end
end
