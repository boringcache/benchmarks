#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C

input=$(pwd -P)
output="$input/screen-output"
scratch=$(mktemp -d)
checkout="$scratch/case"
prefix=${BENCH_SCREEN_PREFIX:?}
seed=fdfc6b6c1fe7eae65a0e383f32bf7cb8db3f6de8
changed=26b1c4e132d81d0afc80390c504fa4cc54da5ffe
mkdir -p "$output" "$checkout"

{
  uname -sm
  nproc
  lscpu | awk '/Model name/ {print}'
  head -1 /proc/meminfo
  df -P "$scratch"
  boringcache --version
} > "$output/machine.txt"

test "$(nproc)" = 8
if ! command -v protoc >/dev/null; then
  sudo -n apt-get update -qq
  sudo -n apt-get install -y -qq protobuf-compiler
fi

if ! command -v rustup >/dev/null; then
  rustup_base=https://static.rust-lang.org/rustup/dist/x86_64-unknown-linux-gnu
  curl --retry 2 -fsSL "$rustup_base/rustup-init" -o "$scratch/rustup-init"
  curl --retry 2 -fsSL "$rustup_base/rustup-init.sha256" -o "$scratch/rustup-init.sha256"
  (cd "$scratch" && sha256sum --check rustup-init.sha256)
  chmod +x "$scratch/rustup-init"
  "$scratch/rustup-init" -y --profile minimal --default-toolchain 1.91.1 --no-modify-path
fi
export PATH="$HOME/.cargo/bin:$PATH"
rustup toolchain install 1.91.1 --profile minimal
read -r sccache_version sccache_archive sccache_sha < <(python3 - "$input/managed-tools.toml" <<'PYTHON'
import sys
import tomllib

with open(sys.argv[1], "rb") as source:
    tools = tomllib.load(source)["tools"]
sccache = next(tool for tool in tools if tool["name"] == "sccache")
release = next(release for release in sccache["releases"] if release["host"] == "linux-x86_64")
print(sccache["version"], f'sccache-v{sccache["version"]}-{release["slug"]}', release["sha256"])
PYTHON
)
curl --retry 2 -fsSL "https://github.com/mozilla/sccache/releases/download/v$sccache_version/$sccache_archive.tar.gz" -o "$scratch/sccache.tar.gz"
printf '%s  %s\n' "$sccache_sha" "$scratch/sccache.tar.gz" | sha256sum --check
tar -xzf "$scratch/sccache.tar.gz" -C "$scratch" "$sccache_archive/sccache"
export PATH="$scratch/$sccache_archive:$PATH"
export RUSTUP_TOOLCHAIN=1.91.1
export CARGO_INCREMENTAL=0
export RUSTFLAGS='-C debug-assertions=no'
export CARGO_BUILD_JOBS=8
cargo -V >> "$output/machine.txt"
sccache --version >> "$output/machine.txt"
rustc -vV >> "$output/machine.txt"
protoc --version >> "$output/machine.txt"

git init -q "$scratch/source"
for sha in "$seed" "$changed"; do
  git -C "$scratch/source" fetch --quiet --depth=1 https://github.com/PostHog/posthog.git "$sha"
  git -C "$scratch/source" update-ref "refs/heads/source-$sha" "$sha"
done

measure() {
  local lane=$1 phase=$2 sha=$3 trace="$output/$1-$2"
  local -a access=(--write)
  if [[ "$phase" == repeat ]]; then access=(--read-only); fi

  mkdir -p "$trace"
  rm -rf "$checkout/upstream" "$HOME/.cargo/registry" "$HOME/.cargo/git"
  git clone --quiet --shared --no-checkout "$scratch/source" "$checkout/upstream"
  git -C "$checkout/upstream" checkout --quiet --detach "$sha"
  printf '\n/target/\n' >> "$checkout/upstream/.git/info/exclude"
  sed "s/tag = \"posthog-mcp-/tag = \"$prefix-$lane-/g" "$input/posthog-mcp.toml" > "$checkout/.boringcache.toml"
  if [[ "$lane" == target-only ]]; then
    sed -i 's/compiler-cache = "sccache"/compiler-cache = "none"/' "$checkout/.boringcache.toml"
  elif [[ "$lane" == compiler-only ]]; then
    sed -i 's/, "cargo-target"//' "$checkout/.boringcache.toml"
  fi
  cp "$checkout/.boringcache.toml" "$trace/plan.toml"
  printf '%s\n' "$sha" > "$trace/source"
  printf 'Running %s %s at %.12s\n' "$lane" "$phase" "$sha"

  export CARGO_TARGET_DIR="$checkout/upstream/target"
  export CARGO_LOG=cargo::core::compiler::fingerprint=info
  export BORINGCACHE_OBSERVABILITY_JSONL_PATH="$trace/boringcache.jsonl"
  local result=0
  (
    cd "$checkout/upstream/rust"
    /usr/bin/time -f '%e %U %S %M' -o "$trace/time.txt" \
      boringcache cargo --no-platform --phase-evidence-json "$trace/restore.json" "${access[@]}" -- build -p feature-flags
  ) > "$trace/stdout.log" 2> "$trace/stderr.log" || result=$?
  printf '%s\n' "$result" > "$trace/exit-status"
  if [[ "$result" != 0 ]]; then
    tail -35 "$trace/stderr.log"
    return "$result"
  fi

  test -x "$CARGO_TARGET_DIR/debug/feature-flags"
  test -z "$(git -C "$checkout/upstream" status --porcelain=v1 --untracked-files=normal)"
  (
    cd "$CARGO_TARGET_DIR"
    find . -type f \( -name '*.rlib' -o -name '*.rmeta' -o -name '*.so' -o -name '*.d' -o \
      -name feature-flags -o -path '*/out/*' -o -path '*/build/*/output' \) -print0 |
      sort -z | xargs -0r sha256sum
  ) > "$trace/outputs.sha256"
  printf 'Finished %s %s in %s seconds\n' "$lane" "$phase" "$(cut -d' ' -f1 "$trace/time.txt")"
}

for lane in composite target-only compiler-only; do measure "$lane" seed "$seed"; done
for lane in compiler-only target-only composite; do measure "$lane" repeat "$seed"; done
for lane in composite target-only compiler-only; do measure "$lane" rolling "$changed"; done
