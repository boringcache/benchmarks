require "fileutils"
require "json"

module PostHogReplayPlus
  APP_TASKS = %w[frontend plugin-transpiler].freeze
  RUST_TASKS = {
    "hogvm-node" => "rust/common/hogvm/node",
    "replay-anonymizer" => "rust/replay-anonymizer-node",
    "ai-research-v4-native" => "rust/ai-research/replay-core-v4-node"
  }.freeze
  NODE_TASKS = %w[plugin-transpiler replay-headless nodejs].concat(RUST_TASKS.keys).freeze
  SECRET = "boringcache-tool-cache-env"
  CARGO_TARGET = "/var/cache/posthog/cargo-target"
  CARGO_MOUNT = '--mount=type=cache,id=posthog-cargo-target-${TARGETARCH},target=' + CARGO_TARGET + ",sharing=locked"
  RUST_ENV = %w[CARGO_INCREMENTAL CARGO_TARGET_DIR CC CXX RUSTC_WRAPPER SCCACHE_*].freeze
  SCCACHE_INSTALL = <<~'DOCKERFILE'.freeze
    ARG TARGETARCH
    RUN case "$TARGETARCH" in \
        amd64) arch=x86_64; digest=67c4a96dd237c1f518f6b36083f270f9976d516f1e57fce891755ea782e50006 ;; \
        arm64) arch=aarch64; digest=821a86343191aa1cbab74bd42f9e93c9a63bf85e4742945f40d3ae84193c1c77 ;; \
        *) echo "Unsupported sccache architecture: $TARGETARCH" >&2; exit 1 ;; \
        esac && \
        asset="sccache-v0.17.0-$arch-unknown-linux-musl" && \
        wget -qO /tmp/sccache.tar.gz "https://github.com/mozilla/sccache/releases/download/v0.17.0/$asset.tar.gz" && \
        printf '%s  %s\n' "$digest" /tmp/sccache.tar.gz | sha256sum -c - && \
        tar -xOzf /tmp/sccache.tar.gz "$asset/sccache" > /usr/local/bin/sccache && \
        chmod 0755 /usr/local/bin/sccache && \
        rm /tmp/sccache.tar.gz
  DOCKERFILE

  def self.prepare(command)
    index = command.index("--file") or raise "The PostHog build has no Dockerfile"
    source_file = command.fetch(index + 1)
    node = File.basename(source_file) == "Dockerfile.node"
    if node
      RUST_TASKS.each_value do |directory|
        scripts = JSON.parse(File.read("upstream/#{directory}/package.json")).fetch("scripts")
        raise "#{directory} must copy the addon out of CARGO_TARGET_DIR" unless scripts.fetch("build:move-lib").include?("CARGO_TARGET_DIR")
      end
    end

    dockerfile = "overlay/#{File.basename(source_file)}"
    FileUtils.mkdir_p("overlay")
    File.write(dockerfile, patch_dockerfile(File.read(source_file), node:))
    File.write("upstream/turbo.json", patch_turbo(File.read("upstream/turbo.json"), node:))
    command[index + 1] = dockerfile
  end

  def self.patch_dockerfile(source, node:)
    tasks = []
    if node
      raise "Missing the PostHog Node build stage" unless source.include?("WORKDIR /code\n")

      source = source.sub("WORKDIR /code\n", SCCACHE_INSTALL + "\nWORKDIR /code\n")
    end

    patched = source.gsub(/^RUN (?:[^\n]*\\\n)*[^\n]*/) do |instruction|
      task = instruction[/\bbin\/turbo --filter=@posthog\/([a-z0-9-]+) build\b/, 1]
      next instruction unless task

      tasks << task
      wrap_task(instruction.delete_prefix("RUN "), rust: RUST_TASKS.key?(task), node:)
    end
    expected = node ? NODE_TASKS : APP_TASKS
    raise "Expected PostHog Turbo tasks #{expected.join(', ')}; found #{tasks.join(', ')}" unless tasks.sort == expected.sort

    patched
  end

  def self.wrap_task(command, rust:, node:)
    mounts = command[/\A(?:--mount=\S+[ \t]*\\\n[ \t]*)*/]
    script = command.delete_prefix(mounts)
    flags = "--mount=type=secret,id=#{SECRET},required=true"
    flags += " #{CARGO_MOUNT}" if rust
    setup = ". /run/secrets/#{SECRET} && "
    setup += "export CARGO_TARGET_DIR=#{CARGO_TARGET} && " if rust
    declaration = node ? "" : "ARG TARGETARCH\n"
    "#{declaration}RUN #{flags} \\\n    #{mounts}#{setup}#{script}"
  end

  def self.patch_turbo(source, node:)
    raise "Unexpected PostHog Turbo config" unless source.start_with?("{\n") && !source.match?(/^\s*"global(?:PassThrough)?Env"\s*:/)

    fields = ['    "globalEnv": ["TARGETARCH"],']
    fields << "    \"globalPassThroughEnv\": #{JSON.generate(RUST_ENV)}," if node
    source.sub("{\n", "{\n#{fields.join("\n")}\n")
  end

  private_class_method :wrap_task
end
