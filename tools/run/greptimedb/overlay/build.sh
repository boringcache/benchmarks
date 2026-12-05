#!/usr/bin/env bash
set -euo pipefail

(
  cd upstream
  make build-by-dev-builder CARGO_PROFILE=nightly FEATURES=servers/dashboard BASE_IMAGE=ubuntu
)

uid=$(id -u)
gid=$(id -g)
sudo -n find -P cargo-registry cargo-git upstream/target \
  \( ! -uid "$uid" -o ! -gid "$gid" \) -exec chown -h -- "$uid:$gid" {} +
