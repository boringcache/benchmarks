#!/bin/sh
set -eu
umask 077

tools="$(dirname "$0")/worker-tools"
if [ ! -x "$tools/buildkit-qemu-aarch64" ]; then
  mkdir -p "$tools"
  archive_line=$(awk '/^ARCHIVE_BELOW$/ { print NR + 1; exit }' "$0")
  tail -n +"$archive_line" "$0" | tar -xzf - -C "$tools"
fi

export PATH="$tools:$PATH"
exec "$tools/boringcache" "$@"
ARCHIVE_BELOW
