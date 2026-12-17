set -euo pipefail
case "$TOOL" in
  go) go test -count=1 ./common/paths ;;
  cargo) cargo test --locked -p grep-cli --lib ;;
  npm) npm ci --ignore-scripts --no-audit && ./node_modules/.bin/tsc src/async-function.ts --target es2022 --module es2022 --moduleResolution bundler --declaration --emitDeclarationOnly --outDir generated && test -s generated/async-function.d.ts ;;
  pnpm) pnpm install --frozen-lockfile && pnpm build && test -s dist/defu.mjs ;;
  yarn) yarn install --frozen-lockfile --ignore-scripts && test -x node_modules/.bin/gulp ;;
  pip)
    python3 -m venv .venv
    .venv/bin/pip install -r requirements-dev.txt
    .venv/bin/python -c 'import requests; assert requests.Request("GET","https://example.org/").prepare().url == "https://example.org/"'
    ;;
  uv) uv sync --frozen && .venv/bin/python -c 'import fastapi, uv_docker_example' ;;
  composer) composer install --no-interaction --no-plugins --no-scripts && php -r 'require "vendor/autoload.php"; exit(Composer\Semver\Semver::satisfies("1.55.0", "^1.0") ? 0 : 1);' ;;
  bundle) bundle install && bundle exec rake --version ;;
  maven) mvn -B -ntp -DskipTests compile && test -s target/classes/org/apache/commons/cli/Option.class ;;
  gradle) gradle --no-daemon build && test -s build/libs/gs-gradle-0.1.0.jar ;;
  ccache) auto/configure --with-cc='ccache gcc' && make -j4 && test -x objs/nginx && objs/nginx -v ;;
  nuget) dotnet build Dapper/Dapper.csproj --framework net8.0 && test -n "$(find Dapper/bin -name Dapper.dll -print -quit)" ;;
  swift) swift build --product roll && test -x .build/debug/roll ;;
  *) exit 64 ;;
esac
