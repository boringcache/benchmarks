#!/usr/bin/env bash
set -euo pipefail

protoc_version=29.3
mold_version=2.42.1
arch="$(uname -m)"
case "$arch" in
  x86_64)
    protoc_arch=x86_64
    protoc_sha=3e866620c5be27664f3d2fa2d656b5f3e09b5152b42f1bedbf427b333e90021a
    mold_sha=6ff270c9bf07d2bec5c98aa324eb7c4daf6a1a4d815c05ff1708049616047855
    ;;
  aarch64)
    protoc_arch=aarch_64
    protoc_sha=6427349140e01f06e049e707a58709a4f221ae73ab9a0425bc4a00c8d0e1ab32
    mold_sha=16b025652d3d7456689e6025a77e1903bb2a15e7630877c26cc133f5df95b9c6
    ;;
  *)
    printf 'GreptimeDB runner: unsupported architecture %s\n' "$arch" >&2
    exit 1
    ;;
esac

sudo apt-get update -qq
sudo apt-get install -y --no-install-recommends build-essential ca-certificates curl file git libatomic1 libssl-dev pkg-config unzip

toolchain="$BENCH_DIR/overlay/greptime-toolchain"
mkdir -p "$toolchain" "$CARGO_HOME"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
protoc_asset="protoc-$protoc_version-linux-$protoc_arch.zip"
mold_asset="mold-$mold_version-$arch-linux.tar.gz"
curl -fsSL --retry 3 -o "$scratch/$protoc_asset" "https://github.com/protocolbuffers/protobuf/releases/download/v$protoc_version/$protoc_asset"
curl -fsSL --retry 3 -o "$scratch/$mold_asset" "https://github.com/rui314/mold/releases/download/v$mold_version/$mold_asset"
printf '%s  %s\n' "$protoc_sha" "$scratch/$protoc_asset" "$mold_sha" "$scratch/$mold_asset" | sha256sum --check
unzip -oq "$scratch/$protoc_asset" -d "$toolchain"
tar -xzf "$scratch/$mold_asset" -C "$toolchain" --strip-components=1

(
  cd "$BENCH_DIR/upstream"
  rust_version="$(ruby -rtoml-rb -e 'puts TomlRB.load_file("rust-toolchain.toml").fetch("toolchain").fetch("channel")')"
  rustup toolchain install "$rust_version" --profile minimal
  cargo --version
)

"$PROTOC" --version
test -f "$PROTOC_INCLUDE/google/protobuf/descriptor.proto"
printf 'int main(void) { return 0; }\n' | cc -x c -fuse-ld=mold - -o "$scratch/link-probe"
readelf -p .comment "$scratch/link-probe" | grep -F "mold $mold_version"
"$scratch/link-probe"
