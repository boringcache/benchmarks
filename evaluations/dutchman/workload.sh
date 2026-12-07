#!/usr/bin/env bash
set -euo pipefail

export DUTCHMAN_USER_DIR="$RUNNER_TEMP/dutchman-user"
evidence="$RUNNER_TEMP/dutchman-evidence"
mkdir -p "$evidence"

timed() {
  local step=$1
  shift
  /usr/bin/time -a -o "$evidence/workload.tsv" -f "$step\t%e\t%x" "$@"
}

case "$WORKLOAD" in
  test-x64|test-arm64)
    export CARGO_PROFILE_DEV_DEBUG=0 CARGO_PROFILE_TEST_DEBUG=0
    if [[ "$WORKLOAD" == test-arm64 ]]; then
      export CARGO_BUILD_JOBS=2
      export CARGO_TARGET_AARCH64_UNKNOWN_LINUX_GNU_LINKER="$PWD/scripts/ci-linker.py"
      export DUTCHMAN_LINK_TIMES="$PWD/link-times"
    fi
    timed workspace-tests cargo test --workspace --locked --features dutchman-gui/test-support
    if [[ "$WORKLOAD" == test-x64 ]]; then
      data=$(mktemp -d)
      timed fetch-electronics bash scripts/fetch-electronics.sh x86_64-unknown-linux-gnu "$data/dutchman/modules"
      timed build-electronics env -u DUTCHMAN_USER_DIR cargo build --locked -p dutchman
      timed smoke-electronics env -u DUTCHMAN_USER_DIR XDG_DATA_HOME="$data" bash scripts/smoke-electronics.sh "${CARGO_TARGET_DIR:-target}/debug/dutchman"
      timed no-default-features cargo test --locked -p dutchman --no-default-features
    fi
    ;;
  plugin-host)
    timed install-wasm-tools cargo install --locked wasm-tools --version 1.263.0
    timed build-plugin env CARGO_PROFILE_RELEASE_LTO=false CARGO_PROFILE_RELEASE_DEBUG=0 CARGO_PROFILE_RELEASE_CODEGEN_UNITS=16 \
      cargo build --release --locked --target wasm32-unknown-unknown -p dutchman-plugin
    timed package-plugin env PLUGIN_WASM_MAX_BYTES=200000000 \
      bash scripts/package-plugin.sh "${CARGO_TARGET_DIR:-target}/wasm32-unknown-unknown/release/dutchman_plugin.wasm" plugin-out
    timed component-test env DUTCHMAN_PLUGIN_COMPONENT="$PWD/plugin-out/dutchman.wasm" \
      cargo test --release --locked -p dutchman-plugin --features host-tests --test component fusion_designs_do_not_trap -- --nocapture
    ;;
  *) exit 1 ;;
esac
