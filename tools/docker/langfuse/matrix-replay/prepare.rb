require "json"

recipe = File.expand_path(__dir__)
tool_installer = File.read(File.expand_path("../../shared/install-sccache.Dockerfile", recipe))
profile = ENV.fetch("REPLAY_PROFILE")
lane = ENV.fetch("REPLAY_LANE")
run_scope = [ENV.fetch("GITHUB_RUN_ID"), ENV.fetch("GITHUB_RUN_ATTEMPT")].join("-")
diagnostic = ENV.fetch("REPLAY_DIAGNOSTIC")
abort "Unknown gateway diagnostic" unless %w[isolated-socket serial-cargo local-sccache].include?(diagnostic)
delivery, component = profile.split("-", 2)
abort "Unknown replay lane" unless %w[layers plus].include?(lane)
abort "Unknown replay profile" unless %w[preview-web preview-worker preview-ai-gateway smoke-web smoke-worker].include?(profile)

def replace(text, pattern, replacement)
  count = text.scan(pattern).length
  abort "Expected one match for #{pattern.inspect}, found #{count}" unless count == 1
  text.sub(pattern) { replacement }
end

abort "Could not apply Langfuse's Docker changes" unless system("git", "apply", "#{recipe}/upstream-docker.patch")
sha = IO.popen(%w[git rev-parse HEAD], &:read).strip
abort "Invalid checkout SHA" unless sha.match?(/\A[0-9a-f]{40}\z/)
File.open(".dockerignore", "a") { |f| f.puts "\n/.boringcache.toml" }

dockerfile = "#{component}/Dockerfile"
text = File.read(dockerfile)
if component != "ai-gateway"
  abort "Missing Langfuse's vendored dumb-init files" unless File.file?("scripts/docker/dumb-init/SHA256SUMS")
  downloaded_init = /^# dumb-init is not packaged in UBI;[\s\S]*?(?=^# The UBI EULA)/
  if text.match?(downloaded_init)
    vendored_init = <<~DOCKER
      RUN --mount=type=bind,source=scripts/docker/dumb-init,target=/tmp/dumb-init \\
          cd /tmp/dumb-init && sha256sum --check SHA256SUMS && \\
          install -m 0755 "dumb-init-${TARGETARCH:-amd64}" /mnt/rootfs/usr/bin/dumb-init && \\
          install -d /mnt/rootfs/usr/share/licenses/dumb-init && \\
          install -m 0644 LICENSE-* /mnt/rootfs/usr/share/licenses/dumb-init/

    DOCKER
    text = replace(text, downloaded_init, vendored_init)
  end
  abort "Missing checksum verification for dumb-init" unless text.include?("sha256sum --check SHA256SUMS")
end
sccache_stats = 'if [ "${RUSTC_WRAPPER##*/}" = sccache ]; then sccache --show-stats; fi'
case component
when "web"
  id = "ARG NEXT_PUBLIC_BUILD_ID\nENV NEXT_PUBLIC_BUILD_ID=$NEXT_PUBLIC_BUILD_ID\nENV SENTRY_RELEASE=$NEXT_PUBLIC_BUILD_ID\n"
  text = replace(text, /# Accept build id as NEXT_PUBLIC_BUILD_ID\n#{Regexp.escape(id)}\n/, "")
  original = "RUN --mount=type=cache,id=langfuse-web-next-cache-${TARGETARCH},target=/app/web/.next/cache,sharing=locked \\\n    NODE_OPTIONS='--max-old-space-size-percentage=75' turbo run build --filter=web..."
  split = <<~DOCKER
    RUN NODE_OPTIONS='--max-old-space-size-percentage=75' turbo run build --filter='web^...'

    #{id}
    RUN --mount=type=cache,id=langfuse-web-next-cache-${TARGETARCH},target=/app/web/.next/cache,sharing=locked \\
        NODE_OPTIONS='--max-old-space-size-percentage=75' pnpm --filter=web run build
  DOCKER
  text = replace(text, /#{Regexp.escape(original)}/, split.rstrip)
  matches = text.scan(%r{^RUN (?:/usr/local/go/bin/go install |cd /src/clickhouse-jwt-migrate &&)}).length
  abort "Expected three Go build or module steps, found #{matches}" unless matches == 3
  text = text.gsub(%r{^RUN (?=/usr/local/go/bin/go install |cd /src/clickhouse-jwt-migrate &&)}, "RUN --mount=type=cache,id=langfuse-migrate-go-mod-amd64,target=/go/pkg/mod,sharing=locked ")
  tools = %w[turbo go]
when "worker"
  marker = /^FROM .* toolchain AS audit-tools$/
  text = replace(text, marker, "#{tool_installer.rstrip}\n\n#{text[marker]}")
  old = "turbo run build --filter=worker..."
  text = replace(text, /#{Regexp.escape(old)}$/, "#{old} && \\\n    #{sccache_stats}")
  tools = %w[turbo sccache]
when "ai-gateway"
  marker = /^RUN cargo install --locked --root \/usr\/local --features cli cargo-about@0\.9\.2 &&/
  text = replace(text, marker, "#{tool_installer.rstrip}\n\n#{text[marker]}")
  target = "--mount=type=cache,id=langfuse-gateway-target-amd64,target=/app/ai-gateway/target,sharing=locked"
  text = replace(text, /^RUN cargo build --release --frozen &&/, "RUN #{target} cargo build --release --frozen &&")
  command = <<~DOCKER
    RUN #{target} cargo clean --release --frozen -p ai-gateway -p ai-gateway-guardrail-rules && \\
        cargo auditable build --release --frozen && \\
        install -D -m 0755 target/release/ai-gateway /out/ai-gateway && \\
        #{sccache_stats}
  DOCKER
  text = replace(text, /^RUN cargo auditable build --release --frozen$/, command.rstrip)
  text = replace(text, /^COPY --from=builder \/app\/ai-gateway\/target\/release\/ai-gateway /, "COPY --from=builder /out/ai-gateway ")
  builder = /^FROM .* deps AS builder$/
  settings = {
    "isolated-socket" => "ENV SCCACHE_SERVER_UDS=/tmp/langfuse-sccache.sock",
    "serial-cargo" => "ENV CARGO_BUILD_JOBS=1",
    "local-sccache" => "ENV RUSTC_WRAPPER=sccache",
  }
  text = replace(text, builder, "#{text[builder]}\n\n#{settings.fetch(diagnostic)}")
  tools = diagnostic == "local-sccache" ? [] : %w[sccache]
end
File.write(dockerfile, text)

image = if delivery == "preview"
  "ghcr.io/boringcache/benchmarks-langfuse-docker-replay/#{component}-#{lane}:r#{run_scope}-#{sha[0, 12]}-#{diagnostic}"
else
  "langfuse-docker-replay:local"
end
build_id = delivery == "smoke" ? sha[0, 7] : sha
id_arg = component == "ai-gateway" ? "BUILD_ID" : "NEXT_PUBLIC_BUILD_ID"
arguments = {id_arg => build_id}
if delivery == "preview" && component == "web"
  arguments.merge!(
    "NEXT_PUBLIC_SIGN_UP_DISABLED" => "false",
    "NEXT_PUBLIC_LANGFUSE_CLOUD_REGION" => "DEV",
    "NEXT_PUBLIC_PREVIEW_DEMO_AUTO_SIGN_IN" => "true",
    "NEXT_PUBLIC_PREVIEW_PR_URL" => "https://github.com/langfuse/langfuse/pull/21185",
    "NEXT_PUBLIC_PREVIEW_PR_AUTHOR" => "wochinge",
    "NEXT_PUBLIC_PREVIEW_LAST_UPDATED" => ENV.fetch("PREVIEW_TIMESTAMP"),
  )
elsif delivery == "smoke" && component == "web"
  arguments["NEXT_IGNORE_BUILD_ERRORS"] = "true"
end

command = ["docker", "buildx", "build", "--file", dockerfile, "--platform", "linux/amd64",
  "--provenance=false", "--sbom=false", "--tag", image]
command.push("--target", "runtime") if component == "ai-gateway"
arguments.each { |name, value| command.push("--build-arg", "#{name}=#{value}") }
command.push(delivery == "preview" ? "--push" : "--load", ".")
tag = "lf-#{profile}-#{lane}-#{run_scope}-#{diagnostic}"
tool_tags = tools.map { |tool| "#{tool}:lf-#{component}-#{tool}-#{run_scope}-#{diagnostic}" }
File.write(".boringcache.toml", <<~TOML)
  workspace = "boringcache/benchmarks"

  [adapters.docker]
  tag = "#{tag}"
  no-platform = true
  no-git = true
  fail-on-cache-error = true
  mount-cache = #{lane == "plus"}
  tool-cache = #{JSON.generate(lane == "plus" ? tool_tags : [])}
  command = #{JSON.generate(command)}
TOML
File.open(ENV.fetch("GITHUB_ENV"), "a") do |env|
  env.puts "REPLAY_IMAGE=#{image}", "REPLAY_BUILD_ID=#{build_id}"
end
puts "Preparing #{profile} #{lane} with source #{sha} and cache tag #{tag}"
