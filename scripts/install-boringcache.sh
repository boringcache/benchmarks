#!/usr/bin/env bash
set -euo pipefail

scripts=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
version=${1:-}
if [[ -z "$version" ]]; then
  version="v$(sed -n 's/^boringcache = "\(.*\)"$/\1/p' "$scripts/../versions.toml")"
fi
dir=${2:-${RUNNER_TEMP:-${TMPDIR:-/tmp}}/boringcache-cli}
executable=boringcache
case "$(uname -s)-$(uname -m)" in
  Linux-x86_64) assets=(boringcache-linux-amd64) ;;
  Linux-aarch64|Linux-arm64) assets=(boringcache-linux-arm64) ;;
  Darwin-*) assets=(boringcache-macos-universal libboringcache_xcode_cas-macos-universal.dylib) ;;
  CYGWIN*-x86_64|MINGW*-x86_64|MSYS*-x86_64|UCRT*-x86_64) assets=(boringcache-windows-amd64.exe); executable=boringcache.exe ;;
  *) echo "No BoringCache CLI asset for $(uname -s)-$(uname -m)." >&2; exit 1 ;;
esac

staging=$(mktemp -d)
trap 'rm -rf "$staging"' EXIT

if [[ "$version" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
    --connect-timeout 10 --max-time 60 --retry 3 \
    --output "$staging/install.sh" https://install.boringcache.com/install.sh
  (
    export BORINGCACHE_INSTALLER_SOURCE_ONLY=1
    source "$staging/install.sh"
    prepare_checksum_signature_verification
    download_release_file "$version" SHA256SUMS "$staging/SHA256SUMS"
    if [[ "$VERIFY_CHECKSUM_SIGNATURE" == 1 ]]; then
      download_release_file "$version" SHA256SUMS.bundle "$staging/SHA256SUMS.bundle"
      verify_checksum_signature "$staging" "$version"
    fi
    for asset in "${assets[@]}"; do
      download_release_file "$version" "$asset" "$staging/$asset"
      verify_checksum "$staging" "$asset"
    done
  )
elif [[ "$version" =~ ^vcli-canary-[0-9a-f]{9,40}$ ]]; then
  base="https://github.com/boringcache/cli/releases/download/$version"
  (
    cd "$staging"
    curl --fail --silent --show-error --location --retry 3 --remote-name-all "$base/SHA256SUMS" "${assets[@]/#/$base/}"
    ruby "$scripts/verify-checksums.rb" SHA256SUMS "${assets[@]}"
  )
else
  echo "Invalid BoringCache CLI release tag: $version." >&2
  exit 1
fi

mkdir -p "$dir"
install -m 0755 "$staging/${assets[0]}" "$dir/$executable"
if [[ ${#assets[@]} -gt 1 ]]; then
  install -m 0644 "$staging/${assets[1]}" "$dir/libboringcache_xcode_cas.dylib"
fi

if [[ -n "${CANDIDATE_CLI_ARTIFACT:-}" ]]; then
  candidate="$staging/candidate"
  "$dir/$executable" ci run --oidc-provider github-actions -- \
    "$dir/$executable" artifact pull "$CANDIDATE_CLI_ARTIFACT" "$candidate" --workspace boringcache/benchmarks
  install -m 0755 "$candidate/${assets[0]}" "$dir/$executable"
  "$dir/$executable" --version
fi

if [[ -n "${GITHUB_PATH:-}" ]]; then
  if [[ "${RUNNER_OS:-}" == Windows ]]; then dir=$(cygpath -m "$dir"); fi
  echo "$dir" >> "$GITHUB_PATH"
fi
