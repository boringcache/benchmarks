#!/usr/bin/env bash
set -euo pipefail

case "$(uname -m)" in
  x86_64) sccache_digest=67c4a96dd237c1f518f6b36083f270f9976d516f1e57fce891755ea782e50006 ;;
  aarch64) sccache_digest=821a86343191aa1cbab74bd42f9e93c9a63bf85e4742945f40d3ae84193c1c77 ;;
  *) exit 1 ;;
esac
sccache_asset="sccache-v0.17.0-$(uname -m)-unknown-linux-musl"
tools_dir="$RUNNER_TEMP/dutchman-tools"
mkdir -p "$tools_dir"
curl -fsSL --retry 3 "https://github.com/mozilla/sccache/releases/download/v0.17.0/$sccache_asset.tar.gz" \
  -o "$tools_dir/$sccache_asset.tar.gz"
printf '%s  %s\n' "$sccache_digest" "$tools_dir/$sccache_asset.tar.gz" | sha256sum --check --status
tar -C "$tools_dir" -xzf "$tools_dir/$sccache_asset.tar.gz" "$sccache_asset/sccache"
printf '%s\n' "$tools_dir/$sccache_asset" >> "$GITHUB_PATH"

case "$WORKLOAD" in
  test-arm64)
    sudo apt-get update
    sudo apt-get install -y --no-install-recommends lld
    bash source/scripts/ci-disk-space.sh
    ;;
  test-x64)
    if [[ "${CLEAR_RUNNER_TOOLS:-false}" == true ]]; then
      sudo rm -rf /usr/share/dotnet /usr/local/lib/android /opt/ghc /opt/hostedtoolcache/CodeQL
      df -h /
    else
      bash source/scripts/ci-disk-space.sh
    fi
    ;;
  plugin-host)
    sudo fallocate -l 12G /plugin-swap
    sudo chmod 600 /plugin-swap
    sudo mkswap /plugin-swap
    sudo swapon /plugin-swap
    ;;
  *) exit 1 ;;
esac
