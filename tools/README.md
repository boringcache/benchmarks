# Tools, lanes and cases

Each directory here is a BoringCache adapter command (`docker`, `cargo`, `turbo`, ...).

The release and CI comparisons below start ten first-parent commits behind the
recorded upstream head. Each rolling step uses the same source revision in
every lane.

| Case | Measured operation |
| --- | --- |
| RisingWave | AMD64 production profile with the release feature flags and initialized Debezium submodule. Build and push one GHCR image. Check the published digest and run the upstream playground smoke check after timing. The native lane uses a registry layer cache. |
| GreptimeDB | Build the AMD64 Ubuntu nightly binary with the upstream dev-builder and dashboard features. Archive the host-mounted Cargo registry, git and target directories. Verify the executable. The full nightly also builds other artifacts and runs tests. |
| GreptimeDB native Cargo | Build the same nightly binary in the upstream dev-builder on AMD64 Blacksmith 16c. Start on the archive comparison's original source commit. The Cargo adapter runs inside the container with sccache, the typed target cache and separate Cargo dependency entries. |
| GreptimeDB direct runner | Build the same nightly binary directly on Blacksmith Ubuntu 24.04 AMD64 16c. Compare GitHub Actions archive caching, BoringCache archive caching, and native Cargo Plus from the same seed. All lanes use the checkout's Rust toolchain and the dev-builder versions of Protobuf and mold. The host supplies the system libraries. |
| Meilisearch | Build and push the AMD64 community image with revision metadata. Both Plus lanes use the same Cargo cache mounts and copy the two binaries out of the target mount. |
| Onyx | Build and push the AMD64 devcontainer from the public base images. The native lane uses a registry cache. The comparison covers builds that execute, while upstream CI can skip this job when a published image already matches. |
| vLLM | Build and push the ARM64 CPU test image, including its wheel build and test dependencies. The native lane uses a registry layer cache. The Plus lane persists cache mounts in the image recipe. The comparison uses benchmark registry credentials and covers image production. |
| Dify | Build and push the AMD64 web image. Both Plus lanes use the same pnpm store and Next.js cache mounts. Upstream publishes through Depot, and the native comparison uses GitHub Actions. |
| Trigger.dev | Build and push the AMD64 webapp image. Use commit time for reproducible build metadata and disable Sentry upload. Both Plus lanes retain the upstream pnpm mounts in the recipe. BoringCache also connects Turbo. Upstream publishes through Depot. |
| Twenty | Run the native Nx dependencies and the first of eight Storybook modules shards. Install Yarn dependencies and Chromium before timing. Verify the three dependency build outputs. |

`docker/risingwave-patch` uses the `patch-production` profile from the
[RisingWave Docker sccache PR](https://github.com/risingwavelabs/risingwave/pull/26089).
The PR reports AMD64 Buildkite measurements and uses the same profile in its
ARM64 fast-build workflow. Both architectures run natively on GitHub-hosted
8-vCPU, 32-GB runners and are compared separately. The existing production
profile exceeded the standard runner's memory in
[both lanes](https://github.com/boringcache/benchmarks/actions/runs/47080833959).

Every lane builds the `risingwave` target with debug symbols, initializes the
pinned Debezium submodule and passes the checked-out SHA as `GIT_SHA`. The
timer includes the build, one benchmark GHCR image push, and the selected
cache operations. Verification checks the published image's architecture and
runs RisingWave's playground on that image after timing. The upstream job
loads and tests `risingwave-nodwp` before publishing the final image.
Docker Hub publication and manifest assembly are outside the measurement.

The base lanes use the unmodified PR Dockerfile with layer caching. Both Plus
lanes use the same checksum-verified sccache binary and preserve the Cargo
registry and Git dependency mounts. The native Plus lane uses the
[registry cache](https://docs.docker.com/build/cache/backends/registry/) with
`mode=max` and [cache-dance](https://github.com/reproducible-containers/buildkit-cache-dance)
for the mounts and local sccache directory. BoringCache Plus uses
[Docker tool and mount caching](https://boringcache.com/docs/adapters/docker).
The comparison uses GitHub cache for native compiler objects. The PR's S3
setup uses RisingWave's Buildkite AWS role.

Fresh runs qualify the pinned PR branch. The
[upstream follow-up](https://github.com/risingwavelabs/risingwave/issues/26106)
asks about builds whose Rust layer misses. An identical-source warm run
measures layer replay. The three-commit replay seeds on [a CDC change](https://github.com/risingwavelabs/risingwave/commit/063483dd079e1c1dd171e7b602c1302d81db5823),
repeats that commit warm, then builds [the NATS change](https://github.com/risingwavelabs/risingwave/commit/55d9ead3eaae883ffda7a9734d41b024d83c82ba)
and [the Debezium parser change](https://github.com/risingwavelabs/risingwave/commit/d4ef4ca76783d2a85ee6d9e8d0cf672807f06c87).
These are consecutive first-parent commits on upstream main. They share the
Rust toolchain, Cargo lockfile and Debezium submodule revision. Every replay
lane uses the exact Dockerfile from the pinned PR head; Plus preparation
applies the same cache changes as in fresh qualification. The changed-source
builds need evidence that the Rust build executed and sccache recorded hits.

The experimental `boringcache-risingwave-target` lane adds a Cargo `target/`
cache mount to BoringCache Plus. It copies the release binary and debug symbols
out of the mount and regenerates protobuf sources on fresh checkouts. Compare
it with BoringCache Plus at the same revisions and runner class, including
target mount restore and save. [Docker cache mounts](https://docs.docker.com/build/cache/optimize/#use-cache-mounts)

Case `mise.toml` files pin Node 22.23.4, 24.22.1 or 26.12.1 and Go 1.27.3,
which include the October 2026 certificate security updates. See the
[Node security release](https://nodejs.org/en/blog/vulnerability/october-2026-security-releases)
and [Go release history](https://go.dev/doc/devel/release).
Java cases run `tools/shared/JavaCaTrust.java --apply` with every selected JDK
after installation and before workload downloads. It removes only the two
reviewed eMudhra root fingerprints, preserves unrelated entries and permissions,
and saves the original store without replacing an existing backup. A repair
failure stops preparation. The same preparation applies to every provider lane.
Earlier result records retain their original harness and toolchain selection.

The Zed Cargo case installs the exact Rust version, components and targets
declared in the checked-out source's `rust-toolchain.toml`. Every provider lane
uses that toolchain for both fresh and rolling builds.

The Backend.AI Pants case installs the exact CPython version required by the
checked-out source's `pants.toml`. This applies to every provider lane and keeps
fresh runs on the original interpreter while rolling runs follow upstream.
Pants discovers the installed interpreter through a link in the run's `.bin`
directory so its isolated probes do not need to execute mise shims.
Each lane runs the [upstream packaging command](https://github.com/lablup/backend.ai/blob/2dd550539fbfcb6d1feb685bd4c75b7ede5da9cd/.github/workflows/build-test.yml)
and checks for a nonempty Backend.AI package. This starts a separate
rolling series for packaging. BoringCache scopes the named-cache archive to
`pants.toml`, `pants.ci.toml` and the upstream Python lockfiles, so a dependency
or interpreter change starts a new archive.

The `Upstream benchmark compatibility` workflow checks the Euro-Office,
llama.cpp and PostHog overlays, Backend.AI's packaging command, and Nushell's
Cargo commands against their current upstream branches every day.
It also runs when a pull request changes their setup.
The check prints the exact upstream commit and runs without
benchmark provider credentials or recorded timings. To check a specific
revision, run `bundle exec ruby scripts/check-upstream.rb <case> <sha>`.

PostHog's GitHub-hosted jobs add 4 GiB of swap before cache setup and timing.
Every GitHub-hosted lane gets the same swap allocation for the frontend build.
Nushell's Windows jobs give the upstream tests the long form of `RUNNER_TEMP`.
That keeps the path outside the user profile, so the REPL tests see the full
path in the terminal title, and the path tests see the same spelling as
Windows canonicalization. These jobs also use plain diagnostics
(`NO_GRAPHICS=1`) so the IDE tests see complete error phrases regardless of
the temporary path length.

```
tools/<tool>/
  tool.toml               display name and levels: the capability sets lanes implement
  lanes/<lane>.toml       one provider implementing one level
  <case>/
    case.toml             upstream source, preparation, output check, lane -> runners
    .boringcache.toml     the product plan; [adapters.<tool>].command is the build
    plus/.boringcache.toml  the plan for a plus-level lane, if any (same root-relative paths as the base plan)
    overlay/              upstream changes a lane needs
```

## tool.toml

```toml
[levels]
base = ["layers"]
plus = ["layers", "tool-cache", "mount-cache"]
```

An optional `setup` list applies to every lane of the tool, for example `setup = ["nix"]` so every Nix lane installs Nix the same way.

## lanes/<lane>.toml

```toml
provider = "depot"
level = "base"
runners = ["github"]
secrets = ["DEPOT_TOKEN"]

[env]
TURBO_API = "https://cache.depot.dev"
TURBO_TOKEN = "${DEPOT_TOKEN}"

[warm.env]
TURBO_CACHE = "local:rw,remote:r"
```

| Key | Meaning |
| --- | --- |
| `provider` | `boringcache` runs `boringcache <tool>` in the plan directory; anything else runs the plan's command with the lane's `env` |
| `level` | a level from `tool.toml` |
| `plan` | which plan the lane uses, default `.`; `plus` for a plus-level lane. It is copied to the run directory as its only `.boringcache.toml` |
| `runners` | runner keys from `runners.toml` the lane may use; omitted means any |
| `actions_only` | the lane needs GitHub Actions and is skipped locally |
| `secrets` | environment the lane reads |
| `env`, `warm.env` | environment for the build, and extra environment for warm |
| `paths` | GitHub Actions cache lanes: tool cache paths to save and restore, relative to the run directory |
| `args`, `warm.args` | arguments appended to the plan command, and the warm replacement (for example `--cache-from`/`--cache-to`) |
| `setup` | workflow setup the lane needs: `buildx` (Buildx builder), `actions-runtime` (Actions cache credentials for type=gha and sccache), `cache-dance` (restore the plan Dockerfile cache mounts from the Actions cache after the timer starts, recording the matched key, and save them after the job; restored mount directories that the Dockerfile no longer declares are deleted after the record so they are not saved again), `namespace-cache` (mount the case `shared` paths from the runner profile Namespace cache volume), `ghcr` (log in to GHCR), `depot` (Depot CLI), `vercel` (Vercel Remote Cache token through OIDC), `namespace` (Namespace CLI and remote Buildx builder), `nsc` (Namespace CLI login only, for a BoringCache `--remote` worker that the CLI allocates inside the timer), `hetzner` (connect to the series' long-lived Hetzner worker from the `HETZNER_*` secrets, delete its stored BuildKit state and record its hardware before the timer; `scripts/hetzner-worker.sh create`, `rotate` and `delete` manage the server outside CI; `create` replaces the host key that cloud-init installed, because the server metadata service keeps serving the original user-data), `scaleway` (connect to the Scaleway worker using the `SCALEWAY_*` secrets, clear its stored BuildKit state and record its hardware before timing), `nix` (Nix), `cachix` (Cachix CLI and substituter, no push), `bitrise` (Bitrise Build Cache CLI; the lane activates Bazel, Gradle or Xcode), `nativelink` (local NativeLink server backed by R2) before the timer; `kache` and `mbx` run their actions after the timer starts because they restore cache data |
| `phases` | BoringCache lanes only: run `boringcache <tool> --phase restore`, then the plan command, then `--phase save` (no save on warm), for upstream scripts that run several tool commands, such as Zed's bundle script with Cargo |
| `program`, `replaces` | `program` replaces the leading `replaces` words of the plan command, for example `depot` for `docker buildx` or `mbx` for `cargo` |
| `wrap`, `cold.wrap` | command prefix around the build, for example `cachix watch-exec <cache> --` on cold |
| `finish`, `cold.finish` | commands run after a successful build inside the timer, for example a provider push that would otherwise happen after the job |
| `cli_args` | BoringCache lanes only: flags passed to `boringcache <tool>`, such as `--on-demand`; records carry them in `product_args` and the report shows them beside the CLI version |
| `experimental` | `true` marks an experimental lane, such as the `--on-demand` lanes; records carry `"experimental": true` and the public report leaves them out |
| `label` | job label for a BoringCache lane, needed when two BoringCache lanes share a runner, for example `boringcache on-demand` |
| `reads` | BoringCache lanes only: `{ lane = "<lane>", runner = "<runner key>" }`, a source with the same level, plan, env and `cli_args`. Sample builds use its completed rolling cache with `--read-only`; records include the selected source run and commit. Legacy rolling builds using this setting retain their original previous-step behavior. |
| `cache_keys` | GitHub Actions cache key prefixes the lane's own action saves under, naming `${BENCH_SCOPE}`, such as `kache-${BENCH_SCOPE}-v`; after a rolling step the publish job keeps only the newest entry under each |
| `post_job_save` | actions (`owner/repo`) or step ids that save the lane cache only after the job, such as `reproducible-containers/buildkit-cache-dance`; the collect job records their logged durations as `post_job_save_seconds` and the final `job_conclusion`. Reports include these durations and exclude failed jobs from timings and matched steps. |
| `probe` | lane credential and connection checks for a preflight run; they run in the run directory without an upstream checkout |
| `prepare`, `cold.prepare` | untimed commands the lane runs after the case `prepare`, for every phase or one phase |

## case.toml

```toml
repo = "n8n-io/n8n"
branch = "master"
start_sha = "<40-character sha>"
directory = "upstream"
prepare = ["mise trust && mise install"]
check = "test -s upstream/packages/cli/dist/index.js"
shared = [".pnpm-store"]

[env]
PNPM_CONFIG_STORE_DIR = "${BENCH_DIR}/.pnpm-store"

[runs]
boringcache-turbo = ["github", "local"]
gha = ["github"]
```

| Key | Meaning |
| --- | --- |
| `project` | the project this case belongs to, default the case name; one project run covers every case, lane and runner of the project |
| `repo`, `branch` | upstream GitHub repository and the branch rolling follows |
| `[upstream]` | optional `workflow` path under `.github/workflows/` and `job` key for the upstream build this case models. Phase records include them as `upstream_workflow` and `upstream_job`. |
| `start_sha` | latest first-parent commit on `branch` when the case is added; fresh runs build it and rolling starts from it |
| `rolling_series` | optional integer above 1 that restarts rolling from `start_sha` on new scopes, `<lane>-<runner>-rolling-<series>`, so every lane's cache starts empty; records of earlier series are not read |
| `rolling_stride` | optional integer above 1: each rolling step moves this many first-parent commits, for upstreams that land more commits a day than a step can build; every lane builds the same commits |
| `directory` | where the build command runs, relative to the plan directory, default `.` |
| `prepare` | untimed commands before the build |
| `setup` | shared setup names applied to every lane of this case, such as `ghcr` when every lane publishes its output image |
| `check` | untimed output check after the build |
| `shared` | paths every lane caches (dependencies), relative to the run directory |
| `exclude` | paths under a cached path that Actions cache lanes leave out, relative to the run directory, matching the `exclude` of the BoringCache plan entry |
| `env` | environment for every lane; `${BENCH_DIR}` is the run directory; `${BENCH_SCOPE}` is the run-scoped cache identity (tool, case, lane, runner, run) |
| `runs` | lane name to the runner keys it runs on; keys marked `qualification = true` require a single explicit runner in fresh or preflight mode |
| `script` | optional command every lane runs instead of the plan command, for a build of several tool commands, such as `["bash", "../overlay/fuzz-smoke.sh"]`; BoringCache lanes get `BENCH_BORINGCACHE`, the `boringcache <tool>` prefix with the lane's `cli_args` and `--read-only` on warm, and the script runs each tool command through it with `--skip-restore` and `--skip-save` so only the first restores and the last saves; other lanes run the tool directly |
| `samples` | lane name to runner keys from `runs` reserved for `mode=sample`; excluded from fresh and rolling matrices. Weekly samples select the latest completed GitHub source commit, including when upstream has no newer commit. |
| `nightly` | lane name to runner keys from `runs` that roll only at the first rolling step of each UTC day, on their usual fixed scope; their records carry `"cadence": "nightly"` and the report matches them with each other under the runner `nightly`, without holding back the lanes that run every step |

A `mise.toml` beside `case.toml` pins the case toolchain; it is copied into the run directory.

Each phase runs in `<work>/<tool>/<case>/` (`.work` locally, `$HOME/w` on Actions, or `BENCH_WORK`), rebuilt from scratch for every phase at the same short path, as an upstream checkout would be, so tools that key caches or names on absolute paths behave the same: the plans with run-scoped tags, `overlay/`, and the upstream checkout in `upstream/`. `prepare` and `check` run there with `bash -c`, outside the timer, so their paths start at the run directory (`upstream/...`), not at the plan directory.

Mastodon plus applies its compiler-cache patch to the checked-out upstream
Dockerfile during preparation, preserving that commit's runtime and library
versions. Ferrum verifies each fuzz executable after its smoke run, records the
completed target in `fuzz-verified`, then removes that executable and its package
objects before the next target. These files were already excluded from every
provider's cache; the shared dependency artifacts remain. Failed targets stop
the script before verification or cleanup.

The n8n Docker cases build each upstream Dockerfile with the build arguments
that its target in `docker/docker-bake.hcl` resolves at the checked-out commit:
`n8n`, `runners` and `runners-distroless`. Upstream keeps its base image pins
only in that file, and the Dockerfiles have no defaults for them. Preparation
adds the resolved arguments to the run's plan command, so every lane builds
the same images. It stops if the target builds a different Dockerfile or the
plan already sets one of its arguments.

## Adding

The Euro-Office Docker cases start at DocumentServer
`17072307716b1ab0396f857f396c82f6d1b62293` (21 October 2026), thirty first-parent
commits before `4b107f80ec6edf2b9856f4e23c54fe809383de09`. The rolling history
includes the seed and thirty later commits, with four distinct core revisions.
`euro-office-core` builds the upstream `core` Dockerfile target with the arguments
resolved by its Bake target, then checks `x2t` and `allfontsgen`. Its plus plan
adds ccache launchers and a ccache mount to a generated Dockerfile; both plus
providers use that file and preserve the existing build and vcpkg mounts.
Core revisions that declare `CORE_CCACHE` compile through ccache themselves.
For those, the generated Dockerfile copies the pinned ccache binaries and sets
`CORE_CCACHE=1`. It keeps upstream's `core-ccache` mount only for lanes that
archive local compiler caches.
CMake runs upstream's third-party builder only once per build directory, so
the generated Dockerfile names the build-state mount after a hash of
`core/common.cmake` and `core/Common/3dParty`. A change to the builder or its
dependency list starts the plus lanes with an empty build directory.
All lanes retain the dependency downloads and builds defined at each revision.
The history crosses upstream's migration to anonymous S3 dependency downloads.
`euro-office` builds the upstream `standalone` Bake target, including packaging,
and checks the installed converter and document service. It derives version
arguments and the OS update stamp from the pinned source. Preparation resolves
the upstream Bake graph to JSON and removes its local cache backends; every lane
builds that same definition with its provider's cache configuration. Submodules
stay at their recorded commits. Both cases currently run on GitHub amd64.

`euro-office-cache` runs a separate full-image history at the same source start.
It compares GHCR layers, GHCR layers with native ccache and cache-dance, and
BoringCache layers with ccache tool caching and mount persistence. Both plus
lanes use the same pinned ccache binaries, enable native C/C++ launchers and
retain the existing WASM launchers. The BoringCache lane stores compiler results
remotely without archiving local ccache directories. Both plus lanes persist
native build state, vcpkg packages, WASM build state, the Emscripten cache and
npm downloads. The native and WASM build-state mounts are named after the same
third-party builder hash. The native control also archives its two local
compiler caches.
Cache-dance discovers mounts across the resolved Bake targets and expands their
build arguments. Its extraction and archive saving remain part of the reported
elapsed time. The original layer-only and isolated-core records stay separate.

The standalone comparison uses one cache scope per Bake target, following
[Docker's GHA scope guidance](https://docs.docker.com/build/cache/backends/gha/#scope)
and [registry cache setup](https://docs.docker.com/build/cache/backends/registry/).
Cold and rolling runs export `mode=max`; warm runs only import. The core plus
comparison uses the shared [buildkit-cache-dance setup](https://github.com/reproducible-containers/buildkit-cache-dance).
The full-image plus comparison uses the same native mount-persistence setup
with GHCR layers and the [BoringCache Docker tool-cache interface](https://boringcache.com/docs/adapters/docker).
The workload comes from [DocumentServer's build workflow](https://github.com/Euro-Office/DocumentServer/blob/4b107f80ec6edf2b9856f4e23c54fe809383de09/.github/workflows/build.yml)
and [build-time issue](https://github.com/Euro-Office/DocumentServer/issues/450).

- A case: copy an existing case directory, change `case.toml` and `.boringcache.toml`, run `bin/bench check`.
- A lane: copy a lane file in the same tool, change `provider`, `env` and `runners`.
- A tool: add `tools/<tool>/tool.toml`, a `boringcache-<tool>` lane and one case.

Then run it locally, directly or with each phase in a fresh container:

```sh
bundle install
bin/bench run <tool>/<case> --lane <lane>
bin/bench image
bin/bench run <tool>/<case> --lane <lane> --container
```

`--container` reads BoringCache tokens from `.env` (`BORINGCACHE_RESTORE_TOKEN`, `BORINGCACHE_SAVE_TOKEN`).

## runners.toml

```toml
[depot-4]
label = "depot-ubuntu-24.04-4"
machine = "depot 4c"
env = { BORINGCACHE_EPHEMERAL_PRIVILEGED_RUNNER = "1" }
```

`label` is the `runs-on` value and `machine` names the provider and core count in job labels (GitHub standard runners for public repositories: 4 cores on Linux, 3 on macOS). Docker cases run on the architectures their mirrored upstream job builds, each natively on its own runner (`github` amd64, `github-arm` arm64), so plans carry no `--platform`. `env` applies to every phase on that runner; Depot and Namespace runners are single-tenant and destroyed after the job, which is what the CLI asks before it starts managed BuildKit there.

## On GitHub Actions

`.github/workflows/project.yml` runs one tool for one project, named `<tool> - <project>` (for example `Docker - PostHog`, `Go - Hugo`, `Turbo - n8n`); the tool is the grouping and a project can appear under several tools. `bin/bench matrix <project> --tool <tool>` turns every matching case into one flat list of jobs named `cold: [case ·] machine · lane` and `warm: ...` (for example `cold: github 4c · boringcache`, `warm: github arm 4c · boringcache plus`, `cold: n8n-runners · github 4c · gha`). All `cold` jobs run side by side, then all `warm` jobs. Each job calls `.github/actions/phase`, which runs the same `bin/bench` steps as a local run. A job only receives the secrets its lane lists. Every BoringCache plan sets `fail-on-cache-error = true`, so a cache save or restore that fails fails the phase instead of falling back silently. A product build that fails, or fails its output check, is still recorded with its `exit_status` and `output_ok` and uploaded, then the job fails with an error annotation, in every lane. Setup, prepare and record errors still fail the job, because then nothing was measured.

```sh
gh workflow run project.yml -f tool=Docker -f project=Hugo
gh workflow run project.yml -f tool=Nix -f project=Zed -f mode=preflight
```

A preflight run (`<tool> - <project> (preflight)`) runs lane setup, credential checks and workload capability probes without checking out or building the upstream project. A cold phase refuses to run on a rerun attempt, because the run's cache scope may already hold data; dispatch a fresh run instead.

`mode=replay` uses the three consecutive source revisions pinned in a case's
`[replay]` table. Each lane seeds a new cache on the first revision, reads it
on a fresh runner at the same revision, then updates it at each later revision
in order. The next stage starts after the previous one passes. Each dispatch
has its own cache scope and saves its records as a workflow artifact. Dispatch
a new replay to retry the sequence with an empty cache.

The collect job runs on main and branches. It keeps measured phase times and
adds job status, job URLs, queue and assigned-job times where available, and
logged post-job save durations. When a terminal job supplies no measurement,
the collector records its outcome as `timeout`, `cancelled`, `setup_failure`,
or `no_result`. These entries omit phase time and cannot seed a benchmark
comparison. Measurement rows group by the recorded RAM and total disk
capacity. The publish job writes `recorded-results-<attempt>` to the
repository on main. Branch results require review before they are added.

Linux resource samples for Codex, Ferrum fuzzing, and osquery are in
the job's `diagnostics-*` artifact. Build output appears in the job log.

## Incredibuild qualification

Incredibuild runners require one explicit runner key per project dispatch.
They remain in the report and are excluded from scheduled rolling and sample
runs. Run `incredibuild-availability.yml` for one of `linux`, `windows`, or
`macos`. A GitHub-hosted job records the assignment result and cancels the
availability run if the runner is still unassigned after 15 minutes.

```sh
gh workflow run incredibuild-availability.yml -f runner=linux
gh workflow run project.yml -f tool=Rust/Cargo -f project=codex -f mode=preflight -f lane=gha -f runner=incredibuild
gh workflow run project.yml -f tool=Rust/Cargo -f project=codex -f mode=preflight -f lane=gha -f runner=github-26
gh workflow run project.yml -f tool=Bazel -f project=codex-incredibuild -f mode=preflight -f runner=incredibuild
gh workflow run project.yml -f tool=Docker -f project=posthog-runners -f mode=preflight -f runner=incredibuild
```

The Codex Cargo probe builds a dependency-free crate with and without local
sccache at the inherited file-descriptor limit and at 10,000. Each build has
60 seconds before termination and its own target directory, socket, and cache.
The probe uses the runner's existing interception settings. Its artifact
contains executable resolution, sccache debug logs, process samples and exit
statuses. In the earlier probe, the Incredibuild sccache build stalled at both
limits. The no-sccache trial at 10,000 compiled in 2.11 seconds. The
GitHub-hosted sccache builds passed at both limits.
[Earlier Cargo probe](https://github.com/boringcache/benchmarks/actions/runs/45427772712).
Full Incredibuild Cargo phases require the inherited-limit sccache smoke and
start their timed build with the remaining portion of a 90-minute job budget.

The Codex Bazel preflight tests unprivileged user, mount and PID namespaces
and requires 128 GiB free in the trial workspace. The BoringCache lane caps its
local blob read cache at 8 GiB and reduces the cap to keep 120 GiB available
when the build starts. This is an initial trial budget. Both providers use the
same Bazel directory layout. GitHub-hosted Codex Bazel uses loop-mounted
compressed Btrfs. Incredibuild Codex Bazel uses its native workspace
filesystem. Disk capacity and I/O timings apply to the recorded storage setup.
[Codex Bazel seed](https://github.com/boringcache/benchmarks/actions/runs/45408428372).

PostHog Docker trial phases require eight effective x86-64 CPUs, at least
30 GiB of effective memory, and 120 GiB free on the Docker data filesystem.
Fresh qualification uses GHCR for both image outputs. The GitHub-hosted
PostHog preflight checks swap activation on a file in the runner temp
directory. The retained series 4 replay used BoringCache Registry in the
BoringCache lane and GHCR in the GitHub Actions Cache lane. The report retains
each measurement and omits rolling steps with different recorded registries
from the matched table. The replay's four paired
phases and two additional BoringCache rolling phases passed publication checks
on the 32-GB runner, with zero swap.
[Replay plan](https://github.com/boringcache/benchmarks/blob/16449fec3fdc1bf479ab6ad3104580f55e08b992/tools/docker/posthog-runners/case.toml).

Linux trial artifacts record the reported image version where available, cgroup
v2 limits and pressure, and backing mounts for the workspace and temporary
storage. The Docker sampler includes local BuildKit processes where visible.

## Nushell Cargo history

`cargo/nushell` starts at `396a7588af811612ebfc6de5b090d4f5674d6e51`, the
November 12 upstream commit that moved formatting and Clippy out of the root
job into a parallel lint job. Rolling builds visit every commit.
Fresh builds use that starting source for both cold and warm phases.

Every lane runs the root job's Cargo build, tests and doctests, with its `ci`
profile and `.cargo/ci.toml`. Source files are unchanged. Setup installs the exact
Rust version pinned by each source commit's `rust-toolchain.toml`; floating
channels fail preparation. All lanes use that version and sccache 0.17.0.
Incremental compilation is off in all lanes so sccache can
cache compiler outputs. After the tests, every lane copies `nu` out of
`target` and removes the workspace's test executables, binaries, examples and
their debug files from `target/ci`. Libraries and dependency outputs stay, so
the doctests reuse them and the plus lanes cache them. Upstream stopped caching
workspace crates for the same reason: they are rebuilt on most commits and make
the Windows cache large. The doctests run last, because a BoringCache Cargo
command publishes its cache when it ends. The output check runs the copied
`nu --version` and verifies the checkout is clean. The lint job, standard-library and Python virtualenv tests,
fuzz jobs, WASM job and artifact upload are outside this measurement.

The base lanes compare BoringCache and GitHub Actions compiler caches. The plus
lanes also cache Cargo registry downloads, Git dependencies and `target`.
All four lanes run on GitHub's `ubuntu-24.04`, `macos-26` and `windows-2025` runners,
using the runner's native Rust target. Each platform has separate cache scopes
and records. These are the shared Cargo benchmark cache configurations, not
upstream's `Swatinem/rust-cache` configuration.
Restore, Cargo commands and cache publication are timed; setup is separate.
Warm runs restore without publishing. Compare providers within one platform;
these runs do not reproduce the linked runner comparison or measure full CI time.

Fresh and preflight dispatches accept `runner=macos windows` to select those
platforms. Rolling runs include every configured platform. Series 2 started
from `168db974bad0181a35f4ccd735db0a20cb999d24` with new cache scopes and `nu`
cache tags, and ran formatting, check and Clippy before the build, as the root
job did then. Series 3 follows upstream's split root job from its new starting
source with new cache scopes. Its Windows plus lanes cached every workspace
executable and debug file: `gha-plus` ran out of disk on every step from 7 to
12 ([run 43537134309](https://github.com/boringcache/benchmarks/actions/runs/43537134309)),
and BoringCache plus failed at step 7 when a debug file passed the linker's
size limit (`LNK1140`, [run 43522482334](https://github.com/boringcache/benchmarks/actions/runs/43522482334)).
Series 4 starts from the same source with new cache scopes and removes those
files before the cache is saved. Earlier records remain available.

Sources: [Nushell root CI](https://github.com/nushell/nushell/blob/396a7588af811612ebfc6de5b090d4f5674d6e51/.github/workflows/ci.yml),
[lint job split](https://github.com/nushell/nushell/pull/19453),
[workspace crates left out of the cache](https://github.com/nushell/nushell/pull/19452),
[runner comparison](https://github.com/nushell/nushell/pull/18810),
[osquery context](https://github.com/osquery/osquery/issues/9104#issuecomment-6626417651),
[sccache GitHub cache](https://github.com/mozilla/sccache/blob/v0.17.0/docs/GHA.md),
[BoringCache Cargo setup](https://boringcache.com/docs/adapters/cargo).

## Codex release builds

`cargo/codex-release` starts at `dd6d2c3d66fbd04963cb62a16d80213846242b90`.
Every lane runs the Cargo build from upstream's release workflow for the
`aarch64-apple-darwin` primary bundle: `cargo build --target
aarch64-apple-darwin --release --timings` for `codex`, `codex-code-mode-host`,
`codex-exec-server` and `codex-responses-api-proxy`. The lanes use the
workflow's `CARGO_PROFILE_RELEASE_SPLIT_DEBUGINFO=packed`,
`CARGO_NET_GIT_FETCH_WITH_CLI=true` and `STABLE_GIT_COMMIT`, plus the
checksum-verified rusty_v8 archive that upstream's `setup-rusty-v8` action
downloads. `tools/cargo/shared/codex-rusty-v8.sh` follows that action for a
given target. Upstream builds without `--locked`, so these lanes do too.
Upstream also passes a Statsig client key from a repository variable that is
not public; it is unset in every lane, which changes only that embedded value.

Upstream release tags are a `main` commit plus one change that sets
`[workspace.package] version` in `codex-rs/Cargo.toml`. Before the timer
starts, preparation sets that version to `0.0.0-bench.g<commit>` in
`Cargo.toml` and in the workspace entries of `Cargo.lock`, then commits both
in the benchmark checkout with the upstream commit's date, as a release tag
adds one commit to `main`. The build starts from a clean checkout, which
BoringCache requires before it saves `target`, and `STABLE_GIT_COMMIT` names
that commit. Upstream's release build updates those `Cargo.lock` entries
itself; here that happens before the timer. Each step therefore rebuilds every
workspace crate, as each release does, and the output check runs
`codex --version` to confirm the stamp.

Rolling steps move 20 first-parent commits. Upstream `main` received about 60
commits a day in the week before the case started and made two or three
releases a day, so one step approximates one release interval. Upstream runs
this build on `macos-15-xlarge`, an Apple M2 with 5 vCPUs and 14 GB of
memory. These lanes run on Avrea's
`avrea-macos-26-8-vcpu` runner, an Apple M5 Max with 8 vCPUs and 24 GB of
memory, so absolute times differ from upstream's. GitHub's standard `macos-26`
runner, with 3 cores and 7 GB, did not finish a cold build within the
180-minute job limit. The base lanes compare compiler caches. The plus lanes
also cache Cargo registry downloads, Git dependencies and `target`. Restore,
the Cargo build and cache publication are timed; signing, packaging and the
other release targets are outside this measurement.

Sources: [release workflow](https://github.com/openai/codex/blob/dd6d2c3d66fbd04963cb62a16d80213846242b90/.github/workflows/rust-release.yml),
[rusty_v8 setup](https://github.com/openai/codex/blob/dd6d2c3d66fbd04963cb62a16d80213846242b90/.github/actions/setup-rusty-v8/action.yml),
[sccache GitHub cache](https://github.com/mozilla/sccache/blob/v0.17.0/docs/GHA.md),
[BoringCache Cargo setup](https://boringcache.com/docs/adapters/cargo).

## Docker cases started from recent history

Four Docker cases added on 10 November 2026 start before the upstream head
inspected that day, so each series begins with ten rolling steps of existing
history. `start_sha` is ten strides of first-parent commits before that head.
The stride follows the first-parent commits each branch received in the seven
days before the cases were added.

| Case | Branch head inspected | First-parent commits in 7 days | Stride | Start |
| --- | --- | --- | --- | --- |
| `docker/gram` | `765f9d6a971d0002bb20a2fa5282003486a9c208` | 282 | 10 | 100 commits before head |
| `docker/honeybeepf-llm` | `d671d307c97d939cfcc4ed88f72be3e22b6238c7` | 73 | 3 | 30 commits before head |
| `docker/fred` | `43a0d105e95419faf1a66bf5d9e65f594fb95631` | 27 | 2 | 20 commits before head |
| `docker/dspace` | `ef95eb4edd924854b98ce5c6f9712114f2dda421` | 3 | every commit | 10 commits before head |

Every base lane builds upstream's CI image with the source unchanged.

- `gram` builds `agents/code-runner/Dockerfile`, the image of the `validate`
  job's "Build smoke-test image" step. Upstream runs that step only when the
  image's paths change; rolling builds it at every tenth commit.
- `honeybeepf-llm` builds the root Dockerfile for amd64 with provenance off,
  as upstream pull requests do. Its builder stage pins an x86-64 toolchain, so
  the case has no arm64 runner. The plus lanes persist the apt, Cargo registry
  and target cache mounts the Dockerfile already declares; there is no overlay.
- `fred` follows the `swift` branch and builds the `knowledge-flow-backend`
  image listed in `.github/docker-images.json`, with its build argument.
- `dspace` builds the root Dockerfile on amd64 and arm64 runners, as
  upstream's reusable build does. Upstream CI sets `DOCKER_REGISTRY=ghcr.io`;
  that registry's `dspace-dependencies` image refused an anonymous pull (401)
  in [run 42874265880](https://github.com/boringcache/benchmarks/actions/runs/42874265880),
  so the case keeps the Dockerfile's default, `docker.io`. Its build stage
  starts from the published `dspace-dependencies:latest` image, which upstream
  rebuilds. Lanes of one step pull it at about the same time; steps on
  different days can start from different dependency images. Upstream exports
  its GitHub Actions cache with `mode=min`; the shared `gha` and `ghcr` lanes
  export `mode=max`.
- The `dspace` plus lane adds the BoringCache Maven tool cache to the layer
  cache. Preparation writes `overlay/dspace-maven.Dockerfile` from each step's
  upstream Dockerfile. After the source copy it adds `.mvn/extensions.xml`
  with Maven build cache extension 1.3.0. The `mvn package` command gains
  `-Dmaven.build.cache.alwaysRunPlugins=maven-assembly-plugin:single`, because
  the Dockerfile moves `dspace/target/dspace-installer`, which that goal
  creates, even when the build cache restores the `dspace` module.
  Preparation fails if either upstream line changes. There is no `gha-plus`
  lane. The build runs as the non-root `dspace` user. cache-dance creates the
  restored cache mount as root before the build, so that user cannot write a
  persisted local build cache. A `uid` or `mode` option gives the mount a
  different identity that cache-dance does not restore. Adding the plus lane
  set `rolling_series = 2`, so every DSpace lane restarted from `start_sha`
  with an empty cache.

Sources: [Gram code runner workflow](https://github.com/speakeasy-api/gram/blob/2f2e8c27cfa973101fe639618aa2a3d623f2c4b7/.github/workflows/code-runner.yaml),
[honeybeepf-llm image workflow](https://github.com/honeybee-studio/honeybeepf-llm/blob/b3cb83737e0efa8d40342e57ef5b60c4f9b7c7c0/.github/workflows/docker-publish.yml),
[Fred image list](https://github.com/ThalesGroup/fred/blob/3d18384205a469f691bbf3ca3cb697911bc6b257/.github/docker-images.json),
[DSpace reusable image build](https://github.com/DSpace/DSpace/blob/622fc02e14914a990eba0bc175c2f5dfecf702de/.github/workflows/reusable-docker-build.yml),
[BoringCache Docker tool caches](https://boringcache.com/docs/adapters/docker),
[Maven build cache extension parameters](https://maven.apache.org/extensions/maven-build-cache-extension/parameters.html).

## Weekly runner samples

`samples.yml` dispatches PostHog, Zed and Chroma every Monday at 02:31 UTC. Each sample rebuilds the latest completed rolling commit on a GitHub-hosted runner and restores the BoringCache scope from that rolling build. Sample and rolling workflows share a project concurrency group, and the scheduler treats both as active work. A sample refuses an excluded or failed latest source, or a source older than the latest recorded project step.

The cache tag is mutable; selecting a source record is not an immutable cache-version pin. Serialization prevents this repository's normal rolling workflow from publishing during the sample. External writes and a cancelled run that published cache without recording its result remain limits of source provenance. Sample records retain the selected source run, commit, scope and CLI version. Repeated samples have separate run scopes and do not advance rolling.

For a changed-source sample, pass `-f sha=<full upstream commit SHA>`. The commit must be newer than the selected GitHub cache source and on the upstream branch's first-parent history. This does not wait for the rolling stride or advance rolling. The sample restores the selected source cache without publishing. Records distinguish the build `sha` from `cache_source.sha`. Use the exact tool title and project key so manual samples share rolling concurrency.

### Runner storage cleanup

- Depot can save a project image when `--load` brings the result back to the runner. A Depot build can remove the saved image for that build ID after recording and verifying the local image. [Depot build commands](https://depot.dev/docs/cli/reference/container-builds)
- Blacksmith gives each custom Docker cache key its own disk. After a manual replay, evict its exact key under **Storage → Sticky Disks** once the series has finished. The runner deletion action's Docker option targets the repository's default key. [Blacksmith Docker caching](https://docs.blacksmith.sh/blacksmith-caching/docker-builds) · [Deletion action](https://github.com/useblacksmith/stickydisk-delete)
- Namespace cache volumes can be released by tag in the workspace. Review **Cache Volumes** after a one-off experiment and release its volume when no subsequent job needs it. [Namespace cache volumes](https://namespace.so/changelog)
- Luxor sticky disk generations expire after seven days without a mount. The dashboard can clear an exact key after a replay. Preserve it between replay steps. [Luxor sticky disks](https://luxor.ai/docs/runners/sticky-disks)
- Avrea bills for provisioned persistent disks even when idle. Disable the default disk in repository settings when an experiment finishes and review any named disks there. A reset provisions a replacement and resumes storage charges. [Avrea persistent disks](https://docs.avrea.com/persistent-disks/)

## Daily dependency benchmarks

`deps.yml` runs at 03:17 UTC daily, rotating one of the four dependency cases per day on GitHub-hosted runners. Each case installs the before-lockfile snapshot, restores it for the after-lockfile install, saves the updated cache, then restores and verifies that cache in a new job. Manual runs can select a case and runner keys. An empty case runs all cases.

When a manual run selects GitHub and other runners, additional jobs verify the GitHub-produced BoringCache on those runners. The actions/cache comparison runs across providers only where they share the same backend. Depot and Blacksmith provide separate Actions-compatible cache stores. Records identify which backend served the cache.

The dependency report groups exact source pairs, consumer CPU, CLI/action version, backend and cache source. Only complete passing seed, update and verification cycles contribute timings. Failed or missing stages count as failed samples. For cross-provider rows, install and save describe the source runner; the final restore describes the consumer runner. Records retain the matched Actions key and harness commit. Native Namespace volumes and Blacksmith Docker volumes are build experiments, not dependency archive backends.
