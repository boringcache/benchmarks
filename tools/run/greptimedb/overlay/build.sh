#!/usr/bin/env bash
set -euo pipefail

(
  cd upstream
  make build-by-dev-builder CARGO_PROFILE=nightly FEATURES=servers/dashboard BASE_IMAGE=ubuntu
)

# The dev-builder runs as root and Cargo may create files only root can read.
sudo -n chown -hR -- "$(id -u):$(id -g)" cargo-registry cargo-git upstream/target
