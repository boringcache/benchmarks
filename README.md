# BoringCache benchmarks

Build real projects with BoringCache and other cache providers. Each result identifies the source revision, provider, runner, machine, phase, and GitHub Actions run.

[Results](data/report.md) · [JSON](data/results.json.gz) · [Actions](https://github.com/boringcache/benchmarks/actions) · [Configuration](tools/README.md)

## Schedule

The rolling schedule checks one case per tool at 47 minutes past each hour. It dispatches an idle case in `rolling.toml` when another upstream first-parent commit is available. Each run advances one commit. Running or queued projects wait for a later tick. Each tick's Actions summary lists dispatched, active, current, and failed checks.

Every regular lane of a case builds the same first-parent commit. Step 0 builds `start_sha` with empty rolling caches. Later steps restore and save each lane's fixed cache scope. Recorded build failures advance the series; setup failures without records do not. Fresh runs use separate caches.

Scheduled rolling builds use standard GitHub-hosted runners. Runner samples and dependency benchmarks run on demand. See [sample configuration and measurement limits](tools/README.md#runner-samples).

The report updates at 18:23 UTC daily. Stale BuildKit cache cleanup runs every two hours. The publish job prunes ordinary Actions caches after a rolling run. GitHub may delay scheduled runs.

## Run

Use the Ruby version in `.tool-versions`:

```sh
bundle install
bundle exec bin/bench check
bundle exec bin/bench matrix grpc --tool bazel
gh workflow run project.yml --ref main -f tool=Bazel -f project=grpc -f mode=fresh
```

- `fresh`: cold and warm builds of `start_sha` on separate runners.
- `rolling`: the next upstream commit due at the configured stride.
- `sample`: the latest completed GitHub source commit on the configured sample lanes; optional `-f runner=<keys>` selects other runner sizes.
- `preflight`: setup and the lane's declared probes, without a build.

Add `-f lane=<lane>` to select lanes or `-f cli=vcli-canary-<sha>` to test a published CLI canary in fresh mode. Canary runs are manual. A cold phase cannot be retried under the same run ID; dispatch another fresh run.

Rolling dispatches use the tool's display title, such as `Rust/Cargo`, so scheduled and manual runs share a concurrency group.

Preview the rolling scheduler without starting builds:

```sh
gh workflow run schedule.yml --ref main -f dry_run=true
```

For local builds and report generation:

```sh
bundle exec bin/bench run bazel/grpc --lane boringcache-bazel
bundle exec bin/bench report --results results --out tmp/report
```

Local builds need the lane's tools and credentials. See [configuration](tools/README.md) for container runs and [AGENTS.md](AGENTS.md) for validation commands.

## Results

`results/` contains measurements and provider evidence. `data/report.md` and `data/results.json.gz` report the current lanes and runners, excluding experimental lanes. Times cover cache restore, build, and cache save; checkout, preparation, and output checks are excluded. [Measurement details](docs/results.md) describe matching, failures, cache misses, and post-job saves.

The report command also writes `observations.jsonl` locally. Each line holds one attempt, including failures. The measured phase excludes separately timed post-job saves. `activity` covers the timed phase on a Linux host. A remote build can report the caller's activity under `host_role: caller`. `session_activity` covers the last reported BoringCache session, which can overlap that phase. Use each interval separately. Earlier sessions with byte totals and elapsed time can report derived MiB/s. Missing counters stay absent.

Read and write IOPS and MiB/s use the totals across physical disks divided by the measured seconds. Disk busy time uses the busiest device. Mean in-flight I/O uses weighted device time. Pressure is the share of wall time when at least one task waited. `peak_transfers` counts concurrent cache downloads. `cache` holds measured lookup and write counts. A seeded scope alone does not establish a hit.

The `cache_comparisons` array in `results.json.gz` compares the base and plus lanes of the same tool on the same rolling revision, step, workflow run, attempt, machine, CPU, reported capacity, CLI, seed flag and save timing. It excludes step zero and ambiguous pairs. The report counts failures separately. Timing ratios use only pairs passing both checks with a valid seed. Each revision contributes one median ratio. Values below 1 mean the plus lane finished sooner.

`data/latest/` contains historical measurements. [PLAN.md](PLAN.md) records removed lanes and restarted series.
