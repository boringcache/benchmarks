# Retired PostHog image replay on Luxor

Both Luxor workflows are disabled. The [8-vCPU, 16 GB runner attempt](https://github.com/boringcache/benchmarks/actions/runs/46448006044/job/141950613514) failed during the PR frontend build with `cannot allocate memory`. The [8-vCPU, 32 GiB sandbox attempt](https://github.com/boringcache/benchmarks/actions/runs/46470237942/job/142029806896) failed when its 100 GiB disk ran out of space copying the arm64 Python runtime. In that attempt, the frontend build took 4m 18s on native amd64 and 43m 12s on emulated arm64.

The [replay definition](../.github/workflows/posthog-image-replay.yml) specifies ten pinned first-parent commits in order from oldest to newest. The first commit uses a new cache scope for each image. Later commits were intended to restore and update those scopes after the seed builds passed.

| Case | Measured build |
| --- | --- |
| `posthog-pr-image` | App image for Container Images CI and the normal label build. Publish both architectures to benchmark GHCR. |
| `posthog-cd-image` | The CD image with inline frontend compilation and the pinned SBOM scanner when enabled at that commit. Publish both architectures to benchmark GHCR. |
| `posthog-node-image` | The upstream Node image. Publish both architectures to benchmark GHCR. |
| `posthog-pr-dagster` | Dagster ML based on the same commit's PR image digest. Complete the BuildKit solve without publishing an image. |
| `posthog-cd-dagster` | Dagster ML based on the same commit's CD image digest. Publish both architectures to benchmark GHCR. |

The PR recipe covers label-triggered builds with cache reads enabled. The `no-depot-docker-cache` label overrides that behavior upstream. The CD benchmark uses the inline frontend path and an empty release ID. Production sourcemap processing, release creation, image aliases, and deploy steps are outside the measured workload.

The runner builds `linux/amd64` natively and uses QEMU for `linux/arm64`. Published image checks inspect the resolved digest for both platforms. The Dagster PR check records a completed solve. Cache restore, build, image export or push, and cache save are timed. Job setup and verification occur outside that timer.

All five recipes use Plus to persist BuildKit mounts. The app and Node Dockerfiles source the Turbo cache settings in the build steps. Turbo hashes `TARGETARCH` before reusing task outputs. The Node builder also uses sccache and an architecture-specific Cargo target mount for the three Rust addons. Each addon copies `index.node` out of the mount during its build step. Dagster uses the upstream uv mount.

The [sandbox definition](../.github/workflows/posthog-image-sandbox.yml) paired the checksum-verified release CLI with the arm64 emulator pinned by the managed BuildKit image. The preflight verified both platforms before the cold PR image attempt.

The linked GitHub Actions runs retain the original logs and available benchmark records.
