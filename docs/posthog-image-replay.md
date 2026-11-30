# PostHog image replay on Luxor

The [workflow](../.github/workflows/posthog-image-replay.yml) builds ten pinned first-parent commits from oldest to newest on Luxor's `luxor-ubuntu-large-8c-16g` runner. Select one commit to try the seed. Each job starts on a fresh runner. The first commit builds with a new BoringCache scope for each image. Once all seed builds pass, later commits restore and update those scopes. Each run starts a new set of scopes. A push that changes the replay workflow on the `posthog-image-replay` branch starts the ten-commit replay.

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

The [sandbox workflow](../.github/workflows/posthog-image-sandbox.yml) checks amd64 and arm64 execution on a Luxor Sandbox before running the cold PR image build at the same seed commit. The sandbox has 8 vCPUs, 32 GiB of memory, and a 100 GiB disk. GitHub Actions starts the job and records the result. The worker executable pairs the checksum-verified release CLI with the ARM64 emulator pinned by the managed BuildKit image. The executable installs the emulator in `/usr/local/bin` inside the disposable sandbox so BuildKit can find it after it isolates the build process.

Once the workflow is available in GitHub Actions, choose **Docker - PostHog images (Luxor Plus replay)** and run it with `commits=1` or `commits=10`. Download the `recorded-results-1` artifact or open the run URL in oh my ci. The artifact includes the benchmark's per-job records and source commits. Compare historical Depot records on matching commits and keep platform execution and publication differences visible.
