#!/usr/bin/env bash
set -euo pipefail

recipe=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
cd "${GITHUB_WORKSPACE:?}/source"

case "${1:?expected prepare, warm or verify}" in
  prepare)
    test "$(nproc)" = 4
    test "$(uname -m)" = aarch64
    lscpu | grep -E '^(Architecture|CPU\(s\)|Model name):'
    scope="${CACHE_LANE:?}-${GITHUB_RUN_ID:?}-${GITHUB_RUN_ATTEMPT:?}"
    sha=$(git rev-parse HEAD)
    git apply "$recipe/recipe.patch"
    printf '\n/.boringcache.toml\n' >> .dockerignore
    {
      printf 'workspace = "boringcache/benchmarks"\n\n'
      sed -e "s/langfuse-web-tasks-linux-arm64/langfuse-web-tasks-linux-arm64-$scope/g" \
        -e "s/langfuse-web-image-linux-arm64/langfuse-web-image-linux-arm64-$scope/g" "$recipe/plan.toml"
    } > .boringcache.toml
    printf 'NEXT_PUBLIC_BUILD_ID=%s\nTURBO_TAG=langfuse-web-tasks-linux-arm64-%s\n' "$sha" "$scope" >> "$GITHUB_ENV"
    ;;
  warm)
    host="$RUNNER_TEMP/host"
    out="$RUNNER_TEMP/prune/out"
    mkdir "$host"
    cp web/Dockerfile "$RUNNER_TEMP/prune.Dockerfile"
    printf '\nFROM scratch AS export-pruned\nCOPY --from=pruner /app/out /out\n' >> "$RUNNER_TEMP/prune.Dockerfile"
    docker buildx build --file "$RUNNER_TEMP/prune.Dockerfile" --platform linux/arm64 \
      --target export-pruned --output "type=local,dest=$RUNNER_TEMP/prune" .
    cp "$out/pnpm-lock.yaml" "$out/pnpm-workspace.yaml" "$host"
    cp -a "$out/json/." "$host"
    pnpm --dir "$host" install --frozen-lockfile
    cp -a "$out/full/." "$host"
    install -D scripts/vitest/ci-reporter.ts "$host/scripts/vitest/ci-reporter.ts"
    cd "$host"
    node ./packages/shared/clickhouse/scripts/prepare-migrations.mjs materialize ./packages/shared/clickhouse/migrations
    chmod 755 ./packages/shared/clickhouse/migrations/{clustered,unclustered}
    rm -f ./web/src/middleware.ts
    export BORINGCACHE_DEFAULT_WORKSPACE=boringcache/benchmarks CI=true DOCKER_BUILD=1
    export NEXT_TELEMETRY_DISABLED=1 NEXT_MANUAL_SIG_HANDLE=true NEXT_IGNORE_BUILD_ERRORS=''
    node --version
    pnpm --version
    boringcache ci run --oidc-provider github-actions -- \
      boringcache turbo --tag "${TURBO_TAG:?}" --no-platform --no-git --write --fail-on-cache-error -- \
      pnpm exec turbo run build --filter='web^...' --cache=remote:rw
    ;;
  verify)
    image=langfuse-web-cache-pilot:local
    test "$(docker image inspect --format '{{.Os}}/{{.Architecture}}' "$image")" = linux/arm64
    actual=$(docker run --rm --network none --entrypoint node "$image" \
      -p "require('node:fs').readFileSync('/app/web/.next/BUILD_ID','utf8').trim()")
    test "$actual" = "${NEXT_PUBLIC_BUILD_ID:?}"
    printf 'Verified linux/arm64 image with build ID %s\n' "$actual"
    ;;
  *) exit 2 ;;
esac
