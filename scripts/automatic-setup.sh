set -euo pipefail
get() {
  local url="$1" checksum="$2" target="$3"
  curl -fsSL --retry 3 "$url" -o "$target"
  echo "$checksum  $target" | sha256sum --check
}
cd "$RUNNER_TEMP"
case "$TOOL" in
  cargo)
    get https://github.com/mozilla/sccache/releases/download/v0.20.1/sccache-v0.20.1-x86_64-unknown-linux-musl.tar.gz c9f6c5a3ae84d9da0956b28c357a365827bda33f3383647fc0b67484c74a5ea9 rust.tgz
    tar xzf rust.tgz
    echo "$PWD/sccache-v0.20.1-x86_64-unknown-linux-musl" >>"$GITHUB_PATH"
    ;;
  ccache)
    get https://github.com/ccache/ccache/releases/download/v4.14.4/ccache-4.14.4-linux-x86_64-glibc.tar.gz 239cfd2344a3de92629c7a517fea55f6d81f72bfcfae16075e6415628a57202a c.tgz
    get https://github.com/ccache/ccache-storage-http-go/releases/download/v0.10.1/ccache-storage-http-go-0.10.1-linux-amd64.tar.gz 679a8337cdc32a8bc670a2a91a2c11624d174b41881f0fa14d3c6bd06addf3fe http.tgz
    tar xzf c.tgz
    tar xzf http.tgz
    echo "$PWD/ccache-4.14.4-linux-x86_64-glibc" >>"$GITHUB_PATH"
    echo "$PWD/ccache-storage-http-go-0.10.1-linux-amd64" >>"$GITHUB_PATH"
    ;;
  gradle)
    get https://services.gradle.org/distributions/gradle-8.14.3-bin.zip bd71102213493060956ec229d946beee57158dbd89d0e62b91bca0fa2c5f3531 gradle.zip
    unzip -q gradle.zip
    echo "$PWD/gradle-8.14.3/bin" >>"$GITHUB_PATH"
    echo "JAVA_HOME=$JAVA_HOME_17_X64" >>"$GITHUB_ENV"
    ;;
  pnpm) npm install -g pnpm@10.33.4 ;;
  uv) pipx install uv==0.9.10 ;;
esac
