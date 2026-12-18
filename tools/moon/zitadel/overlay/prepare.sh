set -eu
if [ -d upstream/.moon ]; then
  cat > .bin/moon.tmp <<'SH'
#!/bin/sh
exec "$BENCH_DIR/upstream/node_modules/.bin/moon" "$@"
SH
  chmod +x .bin/moon.tmp
  mv .bin/moon.tmp .bin/moon
  exit 0
fi
case "$(uname -sm)" in
  "Linux x86_64")
    target=x86_64-unknown-linux-musl
    checksum=01b24b69058e3b703f25f95f3fbde39133b74e1ef31610e2336c1f1957628eca ;;
  "Linux aarch64")
    target=aarch64-unknown-linux-musl
    checksum=89a2074cbe283cff8b058844566362f54596492f21fdf3425e1ee4f401635851 ;;
  "Darwin arm64")
    target=aarch64-apple-darwin
    checksum=15e61ab837d9d8cfc7cabf6815ed5e25c5bb7e88505990a34cc075ec0ae5e026 ;;
  *) exit 1 ;;
esac
archive="moon_cli-$target.tar.xz"
curl -fsSL --retry 3 "https://github.com/moonrepo/moon/releases/download/v2.6.10/$archive" -o "$archive"
echo "$checksum  $archive" | shasum -a 256 -c -
tar -xf "$archive" --strip-components 1 -C .bin "moon_cli-$target/moon"
mkdir upstream/.moon
cp overlay/workspace.yml upstream/.moon/
cp overlay/moon.yml upstream/
