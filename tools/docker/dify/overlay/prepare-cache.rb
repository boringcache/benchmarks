require File.join(ENV.fetch("BENCH_ROOT"), "tools/docker/shared/cache-overlay")

CacheOverlay.apply("upstream/web/Dockerfile") do |dockerfile|
  dockerfile.replace(/^RUN pnpm install --frozen-lockfile --ignore-scripts$/, "RUN --mount=type=cache,id=dify-pnpm,target=/pnpm/store,sharing=locked pnpm install --frozen-lockfile --ignore-scripts --store-dir /pnpm/store")
  dockerfile.replace(/^RUN pnpm build$/, "RUN --mount=type=cache,id=dify-next,target=/app/web/.next/cache,sharing=locked pnpm build")
end
