require_relative "test_helper"
require_relative "../../tools/docker/shared/posthog/replay-plus"

class PosthogReplayPlusTest < Minitest::Test
  def test_node_keeps_the_pnpm_mount_and_separates_cargo_targets_by_architecture
    source = <<~'DOCKERFILE'
      FROM node AS nodejs-build
      WORKDIR /code
      RUN --mount=type=cache,id=pnpm,target=/tmp/pnpm-store-v24 \
          pnpm install && \
          bin/turbo --filter=@posthog/plugin-transpiler build
      RUN bin/turbo --filter=@posthog/hogvm-node build
      RUN bin/turbo --filter=@posthog/replay-anonymizer build
      RUN bin/turbo --filter=@posthog/ai-research-v4-native build
      RUN bin/turbo --filter=@posthog/replay-headless build
      RUN bin/turbo --filter=@posthog/nodejs build
    DOCKERFILE

    dockerfile = PostHogReplayPlus.patch_dockerfile(source, node: true)

    assert_includes dockerfile, "FROM node AS nodejs-build\nARG TARGETARCH\nRUN case"
    assert_includes dockerfile, "chmod 0755 /usr/local/bin/sccache"
    assert_includes dockerfile, <<~'DOCKERFILE'
      RUN --mount=type=secret,id=boringcache-tool-cache-env,required=true \
          --mount=type=cache,id=pnpm,target=/tmp/pnpm-store-v24 \
          . /run/secrets/boringcache-tool-cache-env && pnpm install && \
          bin/turbo --filter=@posthog/plugin-transpiler build
    DOCKERFILE
    assert_equal 3, dockerfile.scan('id=posthog-cargo-target-${TARGETARCH},target=/var/cache/posthog/cargo-target,sharing=locked').size
    assert_equal 3, dockerfile.scan('export CARGO_TARGET_DIR=/var/cache/posthog/cargo-target').size
    assert_equal 6, dockerfile.scan('. /run/secrets/boringcache-tool-cache-env').size
  end

  def test_app_declares_target_architecture_for_each_turbo_stage
    source = <<~DOCKERFILE
      FROM node AS frontend
      RUN bin/turbo --filter=@posthog/frontend build
      FROM node AS plugin-transpiler
      RUN bin/turbo --filter=@posthog/plugin-transpiler build
    DOCKERFILE

    dockerfile = PostHogReplayPlus.patch_dockerfile(source, node: false)

    assert_equal 2, dockerfile.scan("ARG TARGETARCH\nRUN --mount=type=secret").size
    refute_includes dockerfile, "posthog-cargo-target"
    assert_raises(RuntimeError) do
      PostHogReplayPlus.patch_dockerfile(source.sub("@posthog/frontend", "@posthog/web"), node: false)
    end
  end

  def test_turbo_hashes_architecture_and_passes_compiler_environment_to_node_tasks
    source = "{\n  \"tasks\": {\"build\": {\"outputs\": [\"index.node\"]}}\n}\n"

    config = JSON.parse(PostHogReplayPlus.patch_turbo(source, node: true))

    assert_equal ["TARGETARCH"], config.fetch("globalEnv")
    %w[CARGO_TARGET_DIR RUSTC_WRAPPER SCCACHE_*].each do |name|
      assert_includes config.fetch("globalPassThroughEnv"), name
    end
    assert_equal ["index.node"], config.dig("tasks", "build", "outputs")
  end
end
