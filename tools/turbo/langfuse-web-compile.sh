#!/usr/bin/env bash
set -euo pipefail

export NODE_ENV=test NEXT_DISABLE_BUILD_CACHE=true NEXT_IGNORE_BUILD_ERRORS=true
export NODE_OPTIONS=--max_old_space_size=8192 CARGO_PROFILE_RELEASE_LTO=thin
export BORINGCACHE_DEFAULT_WORKSPACE=boringcache/benchmarks

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
archive="$root/web-test-compile.tar"
cd "$root/source"

identity() {
  git rev-parse HEAD
  sha256sum pnpm-lock.yaml .env
  node -p 'JSON.stringify([process.platform, process.arch, process.version, process.versions.modules])'
  pnpm --version
}

compile() {
  boringcache ci run --oidc-provider github-actions -- \
    boringcache turbo --tag "${TURBO_SEED_TAG:?}" --no-platform --no-git "$1" --fail-on-cache-error -- \
    pnpm turbo run build:test "--cache=remote:$2"
}

check_outputs() {
  test -s web/.next/BUILD_ID
  test -d web/.next/server
  test -d worker/dist
  node -e 'require("./packages/native").hello("compile-replay")'
}

case "${1:?expected seed, compile, pack, restore or generate}" in
  seed)
    compile --write rw
    check_outputs
    ;;
  compile)
    compile --read-only r
    check_outputs
    ;;
  pack)
    identity > "$RUNNER_TEMP/web-compile-identity.txt"
    outputs=(web/.next packages/native/langfuse-native.linux-x64-gnu.node)
    for output in packages/*/dist worker/dist web/dist; do
      if [[ -d "$output" ]]; then outputs+=("$output"); fi
    done
    du -sh "${outputs[@]}"
    tar -cf "$archive" "${outputs[@]}" -C "$RUNNER_TEMP" web-compile-identity.txt
    wc -c < "$archive"
    ;;
  restore)
    tar -xOf "$archive" web-compile-identity.txt | diff -u - <(identity)
    tar -xf "$archive" --exclude=web-compile-identity.txt
    check_outputs
    pnpm --filter=@langfuse/shared run db:generate
    ;;
  generate)
    case "${DEPLOY_MODE:?}" in
      plain) suffix='' ;;
      azure) suffix='-azure' ;;
      redis-cluster) suffix='-redis-cluster' ;;
      *) exit 2 ;;
    esac
    build_id=$(cat web/.next/BUILD_ID)
    bash scripts/ci/write-web-test-env.sh ".env.dev$suffix.example" .env.runtime
    if [[ "$DEPLOY_MODE" == azure ]]; then shadow=false; else shadow=true; fi
    echo "LANGFUSE_OTEL_INGESTION_WORKER_SHADOW_ENABLED=$shadow" >> .env.runtime
    cp .env.runtime .env
    pnpm --filter web exec dotenv -e ../.env -- next build --experimental-build-mode generate
    test "$build_id" = "$(cat web/.next/BUILD_ID)"
    pnpm --filter web run build:otel-worker
    ;;
  *) exit 2 ;;
esac
