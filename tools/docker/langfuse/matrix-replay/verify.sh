#!/usr/bin/env bash
set -euo pipefail

profile=${REPLAY_PROFILE:?}
component=${profile#*-}
export TELEMETRY_ENABLED=false
compose=(docker compose --project-name langfuse-docker-replay -f docker-compose.build.yml)

if [[ "${1:?}" == start-services ]]; then
  (
    result=0
    "${compose[@]}" up -d --wait --wait-timeout 180 postgres redis minio clickhouse || result=$?
    printf '%s\n' "$result" > "$RUNNER_TEMP/langfuse-services.exit"
  ) > "$RUNNER_TEMP/langfuse-services.log" 2>&1 &
  exit
fi

image=${REPLAY_IMAGE:?}
if [[ "$profile" == preview-* ]]; then
  docker pull "$image"
fi
test "$(docker image inspect --format '{{.Os}}/{{.Architecture}}' "$image")" = linux/amd64
case "$component" in
  web)
    actual=$(docker run --rm --network none --entrypoint node "$image" \
      -p "require('node:fs').readFileSync('/app/web/.next/BUILD_ID', 'utf8').trim()")
    test "$actual" = "${REPLAY_BUILD_ID:?}"
    ;;
  worker)
    docker image inspect --format '{{range .Config.Env}}{{println .}}{{end}}' "$image" |
      grep -Fx "BUILD_ID=${REPLAY_BUILD_ID:?}"
    docker run --rm --network none --workdir /app/worker --entrypoint node "$image" \
      -e 'require("@langfuse/native").hello("docker-replay")'
    ;;
  ai-gateway)
    docker image inspect --format '{{range .Config.Env}}{{println .}}{{end}}' "$image" |
      grep -Fx "BUILD_ID=${REPLAY_BUILD_ID:?}"
    bash ai-gateway/scripts/smoke-image.sh "$image"
    ;;
esac

if [[ "$profile" == smoke-* ]]; then
  override=$(mktemp)
  printf 'services:\n  langfuse-%s:\n    image: %s\n    pull_policy: never\n' "$component" "$image" > "$override"
  compose+=(-f "$override")
  cleanup() {
    if [[ $1 != 0 ]]; then
      "${compose[@]}" ps -a || true
    fi
    "${compose[@]}" down --volumes || true
    rm -f "$override"
  }
  trap 'cleanup "$?"' EXIT
  timeout 185 bash -c "until test -s \"\$1\"; do sleep 1; done" _ "$RUNNER_TEMP/langfuse-services.exit"
  cat "$RUNNER_TEMP/langfuse-services.log"
  test "$(cat "$RUNNER_TEMP/langfuse-services.exit")" = 0
  "${compose[@]}" up --no-build --wait --wait-timeout 180 "langfuse-$component"
  if [[ "$component" == web ]]; then
    health=http://localhost:3000/api/public/health
  else
    health=http://localhost:3030/api/health
  fi
  curl --fail --silent --show-error --retry 10 --retry-delay 2 --retry-all-errors "$health"
  printf '\n'
fi
printf 'Verified linux/amd64 %s with build ID %s\n' "$image" "$REPLAY_BUILD_ID"
