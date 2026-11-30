#!/bin/sh
set -eu
umask 077

tools=/var/cache/boringcache/posthog-worker-tools
if [ ! -x "$tools/buildkit-qemu-aarch64" ]; then
  mkdir -p "$tools"
  archive_line=$(awk '/^ARCHIVE_BELOW$/ { print NR + 1; exit }' "$0")
  tail -n +"$archive_line" "$0" | tar -xzf - -C "$tools"
  install -m 0755 "$tools/buildkit-qemu-aarch64" /usr/local/bin/buildkit-qemu-aarch64
fi

exec "$tools/boringcache" "$@"
ARCHIVE_BELOW
