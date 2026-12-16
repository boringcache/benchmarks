require_relative "test_helper"

class PhaseRunTest < Minitest::Test
  include BenchFixture

  def test_boringcache_lane_runs_cold_then_warm_read_only
    with_fixture_env do
      assert_equal 0, cli("run", "demo/app", "--lane", "boringcache-demo", "--run-id", "r1")
    end

    assert_equal ["demo ", "demo --read-only"], File.readlines(File.join(@root, "stub.log"), chomp: true)
    cold = record("boringcache-demo-local-r1", "boringcache-demo-local-cold")
    assert_equal({ "exit_status" => 0, "output_ok" => true, "sha" => @upstream_sha, "provider" => "boringcache" },
                 cold.slice("exit_status", "output_ok", "sha", "provider"))
    if File.readable?("/proc/stat") && RUBY_PLATFORM.include?("linux")
      activity = cold.dig("observed", "machine", "activity")
      assert_equal "host", activity.fetch("scope")
      assert_operator activity.fetch("interval_ms"), :>, 0
    end
    assert_equal ["boringcache-demo-local-cold.boringcache.jsonl"], cold["evidence"]
    assert_equal({ "operation" => "cache_session_summary", "duration_ms" => 7 }, cold.dig("provider_reported", "cache_session_summary"))
    assert_equal({ "seconds" => 6.06, "image_pull_seconds" => 4.909, "outcomes" => ["started"], "timed" => true }, cold["builder_setup"])
    assert_equal({ "boringcache" => "9.9.9" }, cold["versions"])
    refute cold.key?("upstream_job")
    refute cold.key?("product_env")
    refute cold.key?("plan_settings")
  end

  def test_host_activity_survives_separate_steps_and_the_report
    start = { "cpu" => [0] * 8, "pressure" => { "memory" => 0 }, "disks" => { "sda" => [0] * 6 } }
    finish = { "cpu" => [70, 0, 0, 30, 0, 0, 0, 0], "pressure" => { "memory" => 0 },
               "disks" => { "sda" => [100, 2048, 200, 4096, 500, 1000] } }
    with_fixture_env do
      assert_equal 0, cli("prepare", "demo/app", "--lane", "boringcache-demo", "--phase", "cold", "--run-id", "activity")
      Bench::HostActivity.stub(:snapshot, start) { assert_equal 0, cli("start", "demo/app", "--lane", "boringcache-demo") }
      assert_equal 0, cli("build", "demo/app", "--lane", "boringcache-demo")
      Bench::HostActivity.stub(:snapshot, finish) do
        assert_equal 0, cli("record", "demo/app", "--lane", "boringcache-demo", "--exit-status", "0")
      end
    end

    result = record("boringcache-demo-local-activity", "boringcache-demo-local-cold")
    measured = result.dig("observed", "machine", "activity")
    assert_equal 70.0, measured.fetch("cpu_busy_percent")
    assert_equal 0, measured.fetch("memory_pressure_percent")
    assert_equal (100.0 / result.fetch("seconds")).round(1), measured.fetch("disk_read_iops")
    assert_equal (2.0 / result.fetch("seconds")).round(1), measured.fetch("disk_write_mib_s")
    refute measured.key?("disks")
    report = File.join(@root, "tmp/report")
    Bench::Report.new(File.join(@root, "tmp/results")).write(report)
    row = JSON.parse(File.read(File.join(report, "observations.jsonl")))
    assert_equal measured, row.fetch("activity")
    assert_equal true, row.fetch("passed")
    assert_equal 7, row.fetch("session_ms")
    assert_equal({ "seconds" => 6.06, "timed" => true }, row.fetch("builder_setup"))
  end

  def test_records_the_declared_upstream_workflow_and_job
    path = "tools/demo/app/case.toml"
    write path, File.read(File.join(@root, path)) + <<~TOML

      [upstream]
      workflow = ".github/workflows/ci.yml"
      job = "build"
    TOML

    with_fixture_env { assert_equal 0, cli("run", "demo/app", "--lane", "remote", "--phase", "cold", "--run-id", "upstream") }

    result = record("remote-local-upstream", "remote-local-cold")
    assert_equal [".github/workflows/ci.yml", "build"], result.values_at("upstream_workflow", "upstream_job")
  end

  def test_a_phases_lane_runs_the_plan_command_between_the_restore_and_save_phases
    write "tools/demo/lanes/boringcache-phases.toml", %(provider = "boringcache"\nlevel = "base"\nphases = true\n)
    write "tools/demo/app/case.toml", File.read(File.join(@root, "tools/demo/app/case.toml")).sub("[runs]\n", "[runs]\nboringcache-phases = [\"local\"]\n")
    write "tools/demo/app/.boringcache.toml", <<~TOML
      workspace = "boringcache/benchmarks"
      [adapters.demo]
      tag = "demo-app"
      command = ["bash", "-c", "echo plan >> \\"$STUB_LOG\\" && echo built > upstream/out.txt"]
    TOML
    with_fixture_env do
      assert_equal 0, cli("run", "demo/app", "--lane", "boringcache-phases", "--run-id", "r40")
    end

    assert_equal ["demo --phase restore", "plan", "demo --phase save", "demo --phase restore", "plan"], File.readlines(File.join(@root, "stub.log"), chomp: true)
  end

  def test_a_script_case_runs_every_lane_through_the_script_and_gives_boringcache_lanes_the_cli_prefix
    write "tools/demo/app/case.toml", File.read(File.join(@root, "tools/demo/app/case.toml")).sub("[runs]", %(script = ["bash", "-c", "echo \\"script ${BENCH_BORINGCACHE:-plain}\\" >> \\"$STUB_LOG\\" && if [ -n \\"${BENCH_BORINGCACHE:-}\\" ]; then $BENCH_BORINGCACHE --skip-save test; else echo plain > upstream/out.txt; fi"]\n[runs]))
    with_fixture_env do
      assert_equal 0, cli("run", "demo/app", "--lane", "boringcache-demo", "--run-id", "r50")
      assert_equal 0, cli("run", "demo/app", "--lane", "remote", "--phase", "cold", "--run-id", "r50")
    end

    assert_equal ["script boringcache demo", "demo --skip-save test", "script boringcache demo --read-only", "demo --read-only --skip-save test", "script plain"],
                 File.readlines(File.join(@root, "stub.log"), chomp: true)
    assert_equal true, record("remote-local-r50", "remote-local-cold")["output_ok"]
  end

  def test_cold_refuses_a_rerun_attempt_but_warm_runs
    with_fixture_env do
      ENV["GITHUB_RUN_ATTEMPT"] = "2"
      refute_equal 0, cli("run", "demo/app", "--lane", "remote", "--phase", "cold", "--run-id", "r9")
      assert_equal 0, cli("run", "demo/app", "--lane", "remote", "--phase", "warm", "--run-id", "r9")
    ensure
      ENV.delete("GITHUB_RUN_ATTEMPT")
    end
  end

  def test_plans_get_run_scoped_tags
    with_fixture_env { cli("run", "demo/app", "--lane", "boringcache-demo", "--phase", "cold", "--run-id", "r2") }

    plan = TomlRB.load_file(File.join(@root, ".work/demo/app/.boringcache.toml"))
    assert_equal "demo-app-boringcache-demo-local-r2", plan.dig("adapters", "demo", "tag")
    assert_equal "demo-deps-boringcache-demo-local-r2", plan.dig("entries", "deps", "tag")
  end

  def test_other_lanes_run_the_product_command_with_their_env
    with_fixture_env do
      saved = ENV["BENCH_CACHE_RESTORE_TRACKED"]
      ENV["BENCH_CACHE_RESTORE_TRACKED"] = "true"
      assert_equal 0, cli("run", "demo/app", "--lane", "remote", "--phase", "cold", "--run-id", "r3")
    ensure
      ENV["BENCH_CACHE_RESTORE_TRACKED"] = saved
    end

    output = File.read(File.join(@root, ".work/demo/app/upstream/out.txt"))
    assert_equal "remote-secret\n", output
    assert_equal true, record("remote-local-r3", "remote-local-cold")["output_ok"]
    assert_equal true, record("remote-local-r3", "remote-local-cold")["cache_restore_tracked"]
  end

  def test_case_env_and_directory_apply_to_every_lane
    write "tools/demo/app/case.toml", File.read(File.join(@root, "tools/demo/app/case.toml"))
      .sub("check = ", %(directory = "upstream"\ncheck = )).concat(%([env]\nDEMO_STORE = "${BENCH_DIR}/store"\n))
    write "tools/demo/app/.boringcache.toml", <<~TOML
      [adapters.demo]
      tag = "demo-app"
      command = ["bash", "-c", "echo \\"$DEMO_CACHE $DEMO_STORE\\" > out.txt"]
    TOML

    with_fixture_env { assert_equal 0, cli("run", "demo/app", "--lane", "remote", "--phase", "cold", "--run-id", "r4") }

    run_dir = File.join(@root, ".work/demo/app")
    assert_equal "remote-secret #{run_dir}/store\n", File.read(File.join(run_dir, "upstream/out.txt"))
  end

  def test_rolling_seeds_at_start_sha_then_follows_first_parent_commits
    second = commit_upstream("two")
    third = commit_upstream("three")
    out = StringIO.new

    with_fixture_env do
      3.times { assert_equal 0, cli("run", "demo/app", "--lane", "boringcache-demo", "--phase", "rolling") }
      assert_equal 0, cli("run", "demo/app", "--lane", "boringcache-demo", "--phase", "rolling", out:)
    end

    steps = Dir[File.join(@root, "tmp/results/demo/app/boringcache-demo-local-rolling/*.json")].map { JSON.parse(File.read(it)) }
    assert_equal [[0, @upstream_sha], [1, second], [2, third]], steps.sort_by { it["step"] }.map { it.values_at("step", "sha") }
    assert_equal [false], steps.map { it["cache_seeded"] }.uniq
    assert_equal ["demo "] * 3, File.readlines(File.join(@root, "stub.log"), chomp: true)
    assert_equal "demo/app boringcache-demo rolling: no upstream commit after the last step\n", out.string
  end

  def test_rolling_prepare_uses_the_step_and_commit_it_is_given
    second = commit_upstream("two")
    with_fixture_env do
      assert_equal 0, cli("prepare", "demo/app", "--lane", "remote", "--phase", "rolling", "--sha", second, "--step", "5")
      assert_equal 0, cli("start", "demo/app", "--lane", "remote")
      assert_equal 0, cli("build", "demo/app", "--lane", "remote")
      assert_equal 0, cli("record", "demo/app", "--lane", "remote", "--exit-status", "0")
    end

    assert_equal [5, second], record("remote-local-rolling", "remote-local-rolling-5").values_at("step", "sha")
  end

  def test_a_failed_build_is_recorded_then_fails_the_step_on_actions
    out = StringIO.new
    with_fixture_env do
      ENV["GITHUB_ACTIONS"] = "true"
      assert_equal 0, cli("prepare", "demo/app", "--lane", "remote", "--phase", "cold", "--run-id", "r12")
      assert_equal 0, cli("start", "demo/app", "--lane", "remote")
      assert_equal 1, cli("record", "demo/app", "--lane", "remote", "--exit-status", "1", out:)
    ensure
      ENV.delete("GITHUB_ACTIONS")
    end

    assert_includes out.string, "::error title=demo/app remote cold::exit_status=1 output_ok=false"
    assert_equal 1, record("remote-local-r12", "remote-local-cold")["exit_status"]
  end

  def test_rolling_keeps_one_fixed_tag_that_fresh_runs_never_touch
    commit_upstream("two")
    plan_tag = -> { TomlRB.load_file(File.join(@root, ".work/demo/app/.boringcache.toml")).dig("adapters", "demo", "tag") }
    with_fixture_env do
      assert_equal 0, cli("run", "demo/app", "--lane", "boringcache-demo", "--phase", "cold", "--run-id", "r20")
      assert_equal "demo-app-boringcache-demo-local-r20", plan_tag.call
      assert_equal 0, cli("run", "demo/app", "--lane", "boringcache-demo", "--phase", "rolling")
      assert_equal "demo-app-boringcache-demo-local-rolling", plan_tag.call
      assert_equal 0, cli("run", "demo/app", "--lane", "boringcache-demo", "--phase", "cold", "--run-id", "r21")
      assert_equal 0, cli("run", "demo/app", "--lane", "boringcache-demo", "--phase", "rolling")
      assert_equal "demo-app-boringcache-demo-local-rolling", plan_tag.call
    end

    rolling = Dir[File.join(@root, "tmp/results/demo/app/boringcache-demo-local-rolling/*.json")].map { JSON.parse(File.read(it)) }
    assert_equal [[0, "boringcache-demo-local-rolling", false], [1, "boringcache-demo-local-rolling", false]],
                 rolling.map { it.values_at("step", "cache_scope", "cache_seeded") }.sort
  end

  def test_a_seeded_lane_restores_its_seed_lane_caches_on_its_first_rolling_step_only
    write "tools/demo/lanes/boringcache-seeded.toml", %(provider = "boringcache"\nlevel = "base"\nexperimental = true\nseed = "boringcache-demo"\n)
    write "tools/demo/app/case.toml", File.read(File.join(@root, "tools/demo/app/case.toml")).sub("[runs]\n", "[runs]\nboringcache-seeded = [\"local\"]\n")
    write "bin/boringcache", STUB.sub(%(echo "$tool $*" >> "$STUB_LOG"), %(echo "$tool $* | $(grep -m1 -o 'demo-app-[a-z-]*' .boringcache.toml)" >> "$STUB_LOG"))
    commit_upstream("two")
    with_fixture_env do
      assert_equal 0, cli("run", "demo/app", "--lane", "boringcache-seeded", "--phase", "rolling")
      assert_equal 0, cli("run", "demo/app", "--lane", "boringcache-seeded", "--phase", "rolling")
    end

    assert_equal ["demo --phase restore | demo-app-boringcache-demo-local-rolling", "demo  | demo-app-boringcache-seeded-local-rolling",
                  "demo  | demo-app-boringcache-seeded-local-rolling"], File.readlines(File.join(@root, "stub.log"), chomp: true)
    rolling = Dir[File.join(@root, "tmp/results/demo/app/boringcache-seeded-local-rolling/*.json")].map { JSON.parse(File.read(it)) }
    assert_equal [[0, "boringcache-demo-local-rolling"], [1, nil]], rolling.map { it.values_at("step", "seed_scope") }.sort_by(&:first)
  end

  def test_a_reader_restores_the_previous_step_of_the_lane_it_reads_read_only_and_records_its_steps_apart
    write "tools/demo/lanes/boringcache-reader.toml", %(provider = "boringcache"\nlevel = "base"\nreads = { lane = "boringcache-demo", runner = "local" }\n)
    write "tools/demo/app/case.toml", File.read(File.join(@root, "tools/demo/app/case.toml")).sub("[runs]\n", "[runs]\nboringcache-reader = [\"local\"]\n")
    write "bin/boringcache", STUB.sub(%(echo "$tool $*" >> "$STUB_LOG"), %(echo "$tool $* | $(grep -m1 -o 'demo-app-[a-z-]*' .boringcache.toml)" >> "$STUB_LOG"))
    second = commit_upstream("two")
    out = StringIO.new
    with_fixture_env do
      assert_equal 0, cli("run", "demo/app", "--lane", "boringcache-demo", "--phase", "rolling")
      assert_equal 0, cli("run", "demo/app", "--lane", "boringcache-reader", "--phase", "rolling", "--sha", @upstream_sha, "--step", "0", out:)
      assert_equal 0, cli("run", "demo/app", "--lane", "boringcache-reader", "--phase", "rolling", "--sha", second, "--step", "1")
      _, err = capture_io { assert_equal 1, cli("run", "demo/app", "--lane", "boringcache-reader", "--phase", "cold", "--run-id", "r30") }
      assert_includes err, "boringcache-reader reads another lane's rolling cache, so it runs rolling steps only"
    end

    assert_equal "demo/app boringcache-reader rolling: boringcache-demo on local already saved step 0, so step 0 cannot read its previous step\n", out.string
    assert_equal ["demo  | demo-app-boringcache-demo-local-rolling", "demo --read-only | demo-app-boringcache-demo-local-rolling"], File.readlines(File.join(@root, "stub.log"), chomp: true)
    reader = record("boringcache-reader-local-rolling", "boringcache-reader-local-rolling-1")
    assert_equal ["boringcache-reader-local-rolling", "boringcache-demo-local-rolling", false, true], reader.values_at("scope", "cache_scope", "cache_seeded", "read_only")
  end

  def test_samples_reuse_the_source_scope_without_writing_or_advancing_rolling
    write "tools/demo/lanes/boringcache-reader.toml", %(provider = "boringcache"\nlevel = "base"\nreads = { lane = "boringcache-demo", runner = "local" }\n)
    source = { "step" => 0, "sha" => @upstream_sha, "cache_scope" => "boringcache-demo-local-rolling" }
    with_fixture_env do
      ENV["BENCH_CACHE_SOURCE"] = JSON.generate(source)
      %w[71 72].each do |run|
        assert_equal 0, cli("run", "demo/app", "--lane", "boringcache-reader", "--phase", "sample", "--sha", @upstream_sha,
                           "--step", "0", "--cache-scope", source.fetch("cache_scope"), "--run-id", run)
        saved = record("boringcache-reader-local-sample-#{run}", "boringcache-reader-local-sample-0")
        assert_equal source, saved["cache_source"]
        assert_equal source.fetch("cache_scope"), saved["cache_scope"]
      end
    ensure
      ENV.delete("BENCH_CACHE_SOURCE")
    end
    assert_equal ["demo --read-only", "demo --read-only"], File.readlines(File.join(@root, "stub.log"), chomp: true)
    assert_empty Dir[File.join(@root, "tmp/results/demo/app/*-rolling/*.json")]
  end

  def test_a_seeded_lane_seeds_again_until_it_has_a_passing_step
    write "tools/demo/lanes/boringcache-seeded.toml", %(provider = "boringcache"\nlevel = "base"\nexperimental = true\nseed = "boringcache-demo"\n)
    write "tools/demo/app/case.toml", File.read(File.join(@root, "tools/demo/app/case.toml")).sub("[runs]\n", "[runs]\nboringcache-seeded = [\"local\"]\n")
    write "bin/boringcache", STUB.sub(%(echo "$tool $*" >> "$STUB_LOG"), %(echo "$tool $*" >> "$STUB_LOG"\nif [ "${1:-}" != --phase ] && [ ! -e "$STUB_LOG.failed" ]; then touch "$STUB_LOG.failed"; exit 1; fi))
    commit_upstream("two")
    commit_upstream("three")
    with_fixture_env do
      refute_equal 0, cli("run", "demo/app", "--lane", "boringcache-seeded", "--phase", "rolling")
      assert_equal 0, cli("run", "demo/app", "--lane", "boringcache-seeded", "--phase", "rolling")
      assert_equal 0, cli("run", "demo/app", "--lane", "boringcache-seeded", "--phase", "rolling")
    end

    assert_equal ["demo --phase restore", "demo ", "demo --phase restore", "demo ", "demo "], File.readlines(File.join(@root, "stub.log"), chomp: true)
  end

  def test_a_rolling_lane_restores_nothing_on_its_first_step_then_only_its_newest_cache
    first = rolling_restore_key
    assert_includes first, "restore_key<<BENCH_EOF\n\nBENCH_EOF"
    assert_includes first, "cache_key<<BENCH_EOF\ndemo-app-remote-local-r30-3\nBENCH_EOF"
    assert_includes first, "artifact_key<<BENCH_EOF\ndemo-app-remote-local-rolling-3\nBENCH_EOF"

    assert_includes rolling_restore_key("--continues"), "restore_key<<BENCH_EOF\ndemo-app-remote-local-r30-\nBENCH_EOF"
  end

  def test_a_rerun_of_an_older_rolling_step_never_overwrites_a_newer_one
    recorded = File.join(@root, "recorded")
    write "recorded/demo/app/remote-local-rolling/remote-local-rolling-4-901.json", JSON.generate("step" => 4, "sha" => @upstream_sha)

    assert_includes rolling_restore_key("--recorded", recorded), "ready<<BENCH_EOF\nfalse\nBENCH_EOF"

    write "recorded/demo/app/remote-local-rolling/remote-local-rolling-4-901.json", JSON.generate("step" => 3, "sha" => @upstream_sha)
    assert_includes rolling_restore_key("--recorded", recorded), "ready<<BENCH_EOF\ntrue\nBENCH_EOF"
  end

  def test_a_record_keeps_the_cache_key_the_lane_restored
    with_fixture_env do
      assert_equal 0, cli("prepare", "demo/app", "--lane", "remote", "--phase", "cold", "--run-id", "r31")
      assert_equal 0, cli("start", "demo/app", "--lane", "remote")
      assert_equal 0, cli("build", "demo/app", "--lane", "remote")
      ENV["BENCH_CACHE_RESTORED_KEY"] = "demo-app-remote-local-r30-2"
      ENV["BENCH_CADENCE"] = "nightly"
      assert_equal 0, cli("record", "demo/app", "--lane", "remote", "--exit-status", "0")
    ensure
      ENV.delete("BENCH_CACHE_RESTORED_KEY")
      ENV.delete("BENCH_CADENCE")
    end

    assert_equal ["demo-app-remote-local-r30-2", "nightly"], record("remote-local-r31", "remote-local-cold").values_at("cache_restored_key", "cadence")
  end

  def test_rolling_records_from_separate_dispatches_of_one_step_do_not_collide
    second = commit_upstream("two")
    with_fixture_env do
      %w[777 778].each do |run_id|
        ENV["GITHUB_RUN_ID"] = run_id
        assert_equal 0, cli("prepare", "demo/app", "--lane", "remote", "--phase", "rolling", "--sha", second, "--step", "5")
        assert_equal 0, cli("start", "demo/app", "--lane", "remote")
        assert_equal 0, cli("build", "demo/app", "--lane", "remote")
        assert_equal 0, cli("record", "demo/app", "--lane", "remote", "--exit-status", "0")
      end
    end

    assert_equal [5, 5], %w[777 778].map { record("remote-local-rolling", "remote-local-rolling-5-#{it}")["step"] }
  end

  def test_a_retried_attempt_keeps_the_first_attempts_record
    with_fixture_env do
      assert_equal 0, cli("run", "demo/app", "--lane", "remote", "--phase", "warm", "--run-id", "r14")
      ENV["GITHUB_RUN_ATTEMPT"] = "2"
      assert_equal 0, cli("run", "demo/app", "--lane", "remote", "--phase", "warm", "--run-id", "r14")
    ensure
      ENV.delete("GITHUB_RUN_ATTEMPT")
    end

    assert_nil record("remote-local-r14", "remote-local-warm")["attempt"]
    assert_equal 2, record("remote-local-r14", "remote-local-warm-attempt-2")["attempt"]
  end

  def test_records_carry_when_the_lane_saves_its_cache
    lane = File.join(@root, "tools/demo/lanes/remote.toml")
    with_fixture_env { cli("run", "demo/app", "--lane", "remote", "--phase", "cold", "--run-id", "r15") }
    write "tools/demo/lanes/remote.toml", File.read(lane).sub(/^level = .*$/) { "#{it}\npost_job_save = [\"acme/save-action\"]" }
    with_fixture_env { cli("run", "demo/app", "--lane", "remote", "--phase", "cold", "--run-id", "r16") }

    assert_equal ["in-phase", "post-job"], %w[r15 r16].map { record("remote-local-#{it}", "remote-local-cold")["cache_save_timing"] }
  end

  def test_records_name_the_harness_commit_and_what_the_timer_covers
    with_fixture_env do
      ENV["GITHUB_SHA"] = "0123abcd"
      cli("run", "demo/app", "--lane", "remote", "--phase", "cold", "--run-id", "r40")
    end

    assert_equal({ "commit" => "0123abcd", "timer" => Bench::PhaseRun::TIMER }, record("remote-local-r40", "remote-local-cold")["harness"])
  end

  def test_a_remote_builder_lane_keeps_the_runner_cpu_apart_from_its_machine
    write "tools/demo/lanes/builder.toml", %(provider = "acme"\nlevel = "base"\nmachine = "acme builder"\n)
    with_fixture_env { cli("run", "demo/app", "--lane", "builder", "--phase", "cold", "--run-id", "r41") }

    builder = record("builder-local-r41", "builder-local-cold")
    assert_equal "acme builder", builder["machine"]
    assert_nil builder.dig("observed", "machine")
    assert_equal Etc.nprocessors, builder.dig("observed", "runner_machine", "cores")
  end

  def test_records_the_memory_and_disk_beside_the_cpu
    with_fixture_env { cli("run", "demo/app", "--lane", "remote", "--phase", "cold", "--run-id", "r43") }

    machine = record("remote-local-r43", "remote-local-cold").dig("observed", "machine")
    assert_operator machine["memory_mb"], :>, 0
    assert_operator machine["disk_gb"], :>, 0
    assert_operator machine["disk_free_gb"], :<=, machine["disk_gb"]
  end

  def test_a_remote_worker_lane_records_the_worker_machine
    write "tools/demo/lanes/builder.toml", %(provider = "acme"\nlevel = "base"\nmachine = "acme worker"\n)
    worker = File.join(@root, "worker.json")
    File.write(worker, JSON.generate("provider" => "hetzner", "server_type" => "ccx33", "cores" => 8, "memory_mb" => 31_000))
    with_fixture_env do
      ENV["BENCH_REMOTE_MACHINE"] = worker
      cli("run", "demo/app", "--lane", "builder", "--phase", "cold", "--run-id", "r44")
    ensure
      ENV.delete("BENCH_REMOTE_MACHINE")
    end

    observed = record("builder-local-r44", "builder-local-cold")["observed"]
    assert_equal({ "provider" => "hetzner", "server_type" => "ccx33", "cores" => 8, "memory_mb" => 31_000 }, observed["remote_machine"])
    assert_equal Etc.nprocessors, observed.dig("runner_machine", "cores")
  end

  def test_a_boringcache_lane_passes_its_env_to_the_cli_and_records_the_product_settings
    write "tools/demo/app/.boringcache.toml", File.read(File.join(@root, "tools/demo/app/.boringcache.toml")).sub(%(tag = "demo-app"), %(tag = "demo-app"\ntarget-budget = "25GiB"))
    write "tools/demo/lanes/boringcache-demo.toml", %(provider = "boringcache"\nlevel = "base"\n[env]\nBORINGCACHE_ARCHIVE_SELECTIVE_READS = "1"\n)
    write "bin/boringcache", BenchFixture::STUB.sub("tool=\"$1\"", "echo \"selective=$BORINGCACHE_ARCHIVE_SELECTIVE_READS\" >> \"$STUB_LOG\"\ntool=\"$1\"")
    with_fixture_env { cli("run", "demo/app", "--lane", "boringcache-demo", "--phase", "cold", "--run-id", "r42") }

    assert_includes File.readlines(File.join(@root, "stub.log"), chomp: true), "selective=1"
    assert_equal({ "BORINGCACHE_ARCHIVE_SELECTIVE_READS" => "1" }, record("boringcache-demo-local-r42", "boringcache-demo-local-cold")["product_env"])
    assert_equal({ "target-budget" => "25GiB" }, record("boringcache-demo-local-r42", "boringcache-demo-local-cold")["plan_settings"])
  end

  def test_a_boringcache_lane_passes_its_cli_args_and_records_them
    write "tools/demo/lanes/boringcache-demo.toml", %(provider = "boringcache"\nlevel = "base"\nlabel = "boringcache on-demand"\ncli_args = ["--on-demand"]\nexperimental = true\n)
    with_fixture_env { cli("run", "demo/app", "--lane", "boringcache-demo", "--phase", "cold", "--run-id", "r43") }

    assert_includes File.readlines(File.join(@root, "stub.log"), chomp: true), "demo --on-demand"
    saved = record("boringcache-demo-local-r43", "boringcache-demo-local-cold")
    assert_equal [["--on-demand"], true], saved.values_at("product_args", "experimental")
    assert_equal "boringcache on-demand", catalog.find_case("demo/app").tool.lane("boringcache-demo").label
  end

  def test_a_failed_output_check_fails_the_run
    write "tools/demo/app/case.toml", File.read(File.join(@root, "tools/demo/app/case.toml")).sub(/^check = .*$/, %(check = "false"))

    with_fixture_env { assert_equal 1, cli("run", "demo/app", "--lane", "remote", "--phase", "cold", "--run-id", "r13") }

    assert_equal [0, false], record("remote-local-r13", "remote-local-cold").values_at("exit_status", "output_ok")
  end

  def test_actions_steps_prepare_start_build_and_record_across_processes
    outputs = File.join(@root, "github_output")
    exported = File.join(@root, "github_env")
    with_fixture_env do
      ENV.update("GITHUB_OUTPUT" => outputs, "GITHUB_ENV" => exported)
      assert_equal 0, cli("prepare", "demo/app", "--lane", "remote", "--phase", "cold", "--run-id", "r6", "--github")
      assert_equal 0, cli("start", "demo/app", "--lane", "remote")
      assert_equal 0, cli("build", "demo/app", "--lane", "remote")
      assert_equal 0, cli("record", "demo/app", "--lane", "remote", "--exit-status", "0")
    ensure
      ENV.delete("GITHUB_OUTPUT")
      ENV.delete("GITHUB_ENV")
    end

    assert_includes File.read(outputs), "provider<<BENCH_EOF\nremote\nBENCH_EOF"
    assert_includes File.read(outputs), "cache_key<<BENCH_EOF\ndemo-app-remote-local-r6\nBENCH_EOF"
    assert_includes File.read(exported), "DEMO_CACHE=remote-secret"
    assert_includes File.read(exported), "BENCH_SCOPE=demo-app-remote-local-r6"
    assert_equal [0, true, @upstream_sha], record("remote-local-r6", "remote-local-cold").values_at("exit_status", "output_ok", "sha")
  end

  def test_actions_cache_paths_leave_out_the_case_exclusions
    write "tools/demo/lanes/remote.toml", File.read(File.join(@root, "tools/demo/lanes/remote.toml")).sub("level = \"base\"\n", "level = \"base\"\npaths = [\"upstream/target\"]\n")
    write "tools/demo/app/case.toml", File.read(File.join(@root, "tools/demo/app/case.toml")).sub("[runs]", %(exclude = ["upstream/target/release"]\n[runs]))
    outputs = File.join(@root, "github_output")
    with_fixture_env do
      ENV.update("GITHUB_OUTPUT" => outputs, "GITHUB_ENV" => File.join(@root, "github_env"))
      assert_equal 0, cli("prepare", "demo/app", "--lane", "remote", "--phase", "cold", "--run-id", "r7", "--github")
      assert_equal 0, cli("prepare", "demo/app", "--lane", "boringcache-demo", "--phase", "cold", "--run-id", "r7", "--github")
    ensure
      ENV.delete("GITHUB_OUTPUT")
      ENV.delete("GITHUB_ENV")
    end

    paths = File.read(outputs).scan(/cache_paths<<BENCH_EOF\n(.*?)BENCH_EOF/m).flatten
    dir = File.join(@root, ".work/demo/app")
    assert_equal ["#{dir}/upstream/target\n!#{dir}/upstream/target/release\n", "\n"], paths
  end

  def test_prepare_exports_the_dockerfile_cache_mounts_for_cache_dance_with_platform_ids
    write "tools/demo/app/.boringcache.toml", <<~TOML
      workspace = "boringcache/benchmarks"
      [adapters.demo]
      tag = "demo-app"
      command = ["docker", "buildx", "build", "--file", "overlay/app.Dockerfile", "upstream"]
    TOML
    write "tools/demo/app/overlay/app.Dockerfile", <<~'DOCKERFILE'
      FROM scratch
      # For --mount=type=cache the value of target is the default cache id
      RUN --mount=type=cache,id=apt-${TARGETPLATFORM},target=/var/cache/apt,sharing=locked \
          --mount=type=cache,target=/go/pkg/mod \
          --mount=type=cache,id=go-build-$TARGETARCH,target=/root/.cache/go-build true
      RUN --mount=type=cache,id=apt-${TARGETPLATFORM},target=/var/cache/apt --mount=type=bind,source=.,target=/src,readonly true
      RUN --mount=type=cache,dst=/root/.npm true
    DOCKERFILE
    map = lambda do |setup|
      write "tools/demo/lanes/remote.toml", %(provider = "remote"\nlevel = "base"\nsecrets = ["REMOTE_TOKEN"]\nsetup = #{setup}\n[env]\nDEMO_CACHE = "${REMOTE_TOKEN}"\n)
      outputs = File.join(@root, "github_output")
      FileUtils.rm_f(outputs)
      with_fixture_env do
        ENV.update("GITHUB_OUTPUT" => outputs, "GITHUB_ENV" => File.join(@root, "github_env"), "RUNNER_TEMP" => "/runner")
        assert_equal 0, cli("prepare", "demo/app", "--lane", "remote", "--phase", "cold", "--run-id", "r7", "--github")
      ensure
        %w[GITHUB_OUTPUT GITHUB_ENV RUNNER_TEMP].each { ENV.delete(it) }
      end
      JSON.parse(File.read(outputs)[/cache_dance_map<<BENCH_EOF\n(.*)\nBENCH_EOF/, 1]).transform_values { it.fetch("id") }
    end

    arch = { "x86_64" => "amd64", "aarch64" => "arm64", "arm64" => "arm64" }.fetch(Etc.uname[:machine])
    assert_equal({}, map.(%([])))
    assert_equal({ "/runner/cache-dance/apt-linux/#{arch}" => "apt-linux/#{arch}", "/runner/cache-dance/go/pkg/mod" => "/go/pkg/mod",
                   "/runner/cache-dance/go-build-#{arch}" => "go-build-#{arch}", "/runner/cache-dance/root/.npm" => "/root/.npm" }, map.(%(["cache-dance"])))
  end

  def test_actions_only_lane_is_skipped_locally
    out = StringIO.new
    assert_equal 0, Bench::CLI.new(%w[run demo/app --lane gha], catalog:, out:).call
    assert_equal "skip demo/app gha on local: needs GitHub Actions\n", out.string
  end

  def test_cache_dance_reads_resolved_bake_targets_and_mount_arguments
    write "tools/demo/app/.boringcache.toml", <<~TOML
      [adapters.demo]
      tag = "demo-app"
      command = ["docker", "buildx", "bake", "--file", "overlay/build.json", "app"]
    TOML
    write "tools/demo/app/overlay/deps.Dockerfile", "FROM scratch\nRUN --mount=type=cache,target=/deps true\n"
    inline = <<~'DOCKERFILE'
      FROM scratch
      ARG CACHE_BUST=1
      RUN --mount=type=cache,id=wasm-${CACHE_BUST},target=/build-cache-wasm \
          --mount=type=cache,id=ccache-$TARGETARCH,target=/ccache true
    DOCKERFILE
    write "tools/demo/app/overlay/build.json", JSON.generate("target" => {
      "app" => { "dockerfile-inline" => inline, "args" => { "CACHE_BUST" => "2" } },
      "same" => { "dockerfile-inline" => inline, "args" => { "CACHE_BUST" => "2" } },
      "deps" => { "context" => "overlay", "dockerfile" => "deps.Dockerfile" },
    })
    kase = catalog.find_case("demo/app")
    run = Bench::PhaseRun.new(kase, kase.tool.lane("boringcache-demo"), phase: "cold", runner: "local", scope: "test",
                             work_root: File.join(@root, ".work"), results_dir: File.join(@root, "results"))
    with_fixture_env { run.prepare }
    arch = { "x86_64" => "amd64", "aarch64" => "arm64", "arm64" => "arm64" }.fetch(Etc.uname[:machine])
    assert_equal ["wasm-2", "ccache-#{arch}", "/deps"], run.cache_dance_map("/cache").values.map { it.fetch("id") }
  end

  def test_cache_dance_prune_drops_restored_mounts_the_dockerfile_no_longer_declares
    write "tools/demo/app/.boringcache.toml", <<~TOML
      [adapters.demo]
      tag = "demo-app"
      command = ["docker", "buildx", "build", "--file", "overlay/app.Dockerfile", "upstream"]
    TOML
    write "tools/demo/app/overlay/app.Dockerfile", <<~'DOCKERFILE'
      FROM scratch
      RUN --mount=type=cache,id=build-cache-new,target=/build-cache \
          --mount=type=cache,target=/go/pkg/mod true
    DOCKERFILE
    kase = catalog.find_case("demo/app")
    run = Bench::PhaseRun.new(kase, kase.tool.lane("boringcache-demo"), phase: "cold", runner: "local", scope: "test",
                             work_root: File.join(@root, ".work"), results_dir: File.join(@root, "results"))
    with_fixture_env { run.prepare }
    root = File.join(@root, "cache-dance")
    %w[build-cache-new/state build-cache/state go/pkg/mod/cache go/pkg/old/cache go/other].each do |path|
      FileUtils.mkdir_p(File.dirname(File.join(root, path)))
      File.write(File.join(root, path), "x")
    end
    files = -> { Dir.glob("**/*", base: root).select { File.file?(File.join(root, it)) }.sort }

    assert_equal %w[build-cache go/other go/pkg/old].map { File.join(root, it) }, run.prune_cache_dance(root)
    assert_equal %w[build-cache-new/state go/pkg/mod/cache], files.()

    File.write(File.join(@root, ".work/demo/app/overlay/app.Dockerfile"), "FROM scratch\nRUN true\n")
    assert_equal [], run.prune_cache_dance(root)
    assert_equal %w[build-cache-new/state go/pkg/mod/cache], files.()
  end

  def test_prune_cache_dance_only_touches_cache_dance_lanes
    write "tools/demo/app/.boringcache.toml", <<~TOML
      workspace = "boringcache/benchmarks"
      [adapters.demo]
      tag = "demo-app"
      command = ["docker", "buildx", "build", "--file", "overlay/app.Dockerfile", "upstream"]
    TOML
    write "tools/demo/app/overlay/app.Dockerfile", "FROM scratch\nRUN --mount=type=cache,id=deps-2,target=/deps true\n"
    write "tools/demo/lanes/remote.toml", %(provider = "remote"\nlevel = "base"\nsecrets = ["REMOTE_TOKEN"]\nsetup = ["cache-dance"]\n[env]\nDEMO_CACHE = "${REMOTE_TOKEN}"\n)
    root = File.join(@root, "runner/cache-dance")
    stale = File.join(root, "deps-1/state")
    prune = lambda do |lane|
      FileUtils.mkdir_p([File.dirname(stale), File.join(root, "deps-2")])
      File.write(stale, "x")
      out = StringIO.new
      with_fixture_env do
        ENV.update("GITHUB_OUTPUT" => File.join(@root, "github_output"), "GITHUB_ENV" => File.join(@root, "github_env"), "RUNNER_TEMP" => File.join(@root, "runner"))
        assert_equal 0, cli("prepare", "demo/app", "--lane", lane, "--phase", "cold", "--run-id", "r60", "--github")
        assert_equal 0, cli("prune-cache-dance", "demo/app", "--lane", lane, out:)
      ensure
        %w[GITHUB_OUTPUT GITHUB_ENV RUNNER_TEMP].each { ENV.delete(it) }
      end
      out.string
    end

    assert_equal "", prune.("boringcache-demo")
    assert File.exist?(stale)
    assert_equal "cache-dance: removed deps-1\n", prune.("remote")
    refute File.exist?(File.dirname(stale))
    assert File.directory?(File.join(root, "deps-2"))
  end

  def test_run_tool_uses_build_profile_for_boringcache_and_gha_lanes
    write "tools/run/tool.toml", %(name = "Archive"\n[levels]\nbase = ["archive"]\n)
    write "tools/run/lanes/boringcache-run.toml", %(provider = "boringcache"\nlevel = "base"\ncli_args = ["--profile=build", "--no-git", "--fail-on-cache-error"]\n)
    write "tools/run/lanes/gha.toml", %(provider = "github-actions-cache"\nlevel = "base"\n)
    write "tools/run/app/case.toml", <<~TOML
      repo = "#{File.join(@root, "upstream")}"
      branch = "main"
      start_sha = "#{@upstream_sha}"
      check = "test -s upstream/out.txt"
      shared = ["upstream/.cache"]
      [runs]
      boringcache-run = ["local"]
      gha = ["local"]
    TOML
    write "tools/run/app/.boringcache.toml", <<~TOML
      workspace = "boringcache/benchmarks"
      [entries.app-cache]
      tag = "app-cache"
      path = "upstream/.cache"
      [profiles.build]
      entries = ["app-cache"]
      command = ["bash", "-c", "echo built > upstream/out.txt"]
    TOML

    with_fixture_env do
      assert_equal 0, cli("run", "run/app", "--lane", "boringcache-run", "--run-id", "r70")
      assert_equal 0, cli("run", "run/app", "--lane", "gha", "--run-id", "r71")
    end

    cold = JSON.parse(File.read(File.join(@root, "tmp/results/run/app/boringcache-run-local-r70/boringcache-run-local-cold.json")))
    warm = JSON.parse(File.read(File.join(@root, "tmp/results/run/app/boringcache-run-local-r70/boringcache-run-local-warm.json")))
    gha = JSON.parse(File.read(File.join(@root, "tmp/results/run/app/gha-local-r71/gha-local-cold.json")))
    assert_equal 0, cold["exit_status"]
    assert_equal true, warm["output_ok"]
    assert_equal true, gha["output_ok"]
    assert_equal ["--profile=build", "--no-git", "--fail-on-cache-error"], cold["product_args"]
    log = File.read(File.join(@root, "stub.log"))
    assert_includes log, "run --profile=build --no-git --fail-on-cache-error\n"
    assert_includes log, "run --profile=build --no-git --fail-on-cache-error --read-only\n"
  end

  private
    def cli(*argv, out: StringIO.new)
      Bench::CLI.new([*argv, "--results", File.join(@root, "tmp/results"), "--work", File.join(@root, ".work")], catalog:, out:).call
    end

    def rolling_restore_key(*flags)
      outputs = File.join(@root, "github_output-#{flags.size}")
      with_fixture_env do
        ENV.update("GITHUB_OUTPUT" => outputs, "GITHUB_ENV" => File.join(@root, "github_env"))
        assert_equal 0, cli("prepare", "demo/app", "--lane", "remote", "--phase", "rolling", "--sha", @upstream_sha, "--step", "3",
                            "--cache-scope", "remote-local-r30", *flags, "--github")
      end
      File.read(outputs)
    end

    def record(scope, name)
      JSON.parse(File.read(File.join(@root, "tmp/results/demo/app", scope, "#{name}.json")))
    end
end
