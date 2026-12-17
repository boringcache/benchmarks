require_relative "test_helper"

class AutomaticTest < Minitest::Test
  include BenchFixture

  NAME = "boringcache-automatic"

  def setup
    super
    write "tools/shared/#{NAME}.toml", File.read(File.join(Bench::ROOT, "tools/shared/#{NAME}.toml"))
  end

  def test_real_cases_share_a_job_definition_and_keep_project_setup_only
    Bench::Catalog.new.cases.each do |kase|
      lane = kase.tool.lane(NAME)
      refute_empty kase.runs.fetch(NAME), kase.id
      refute_includes kase.runs.fetch(NAME), "local"
      assert_empty lane.secrets
      assert_equal (kase.setup + kase.tool.setup).uniq, kase.setups(lane)
      plan = TomlRB.load_file(kase.plan_path(lane))
      assert (kase.script || plan.dig("adapters", kase.tool.name, "command") || plan.dig("profiles", "build", "command")).any?, kase.id
    end
  end

  def test_new_job_starts_at_the_existing_step_with_a_distinct_scope
    write "tmp/results/demo/app/boringcache-demo-github-rolling/demo-github-rolling-12.json",
          JSON.generate(step: 12, sha: @upstream_sha, cache_scope: "boringcache-demo-github-rolling")
    commit = commit_upstream("next")
    output = StringIO.new
    assert_equal 0, Bench::CLI.new(%w[matrix app --rolling], catalog:, out: output).call
    jobs = JSON.parse(output.string)
    assert_equal [["13", commit]], jobs.map { it.values_at("step", "sha") }.uniq
    job = jobs.find { it.fetch("lane") == NAME }
    assert_equal "github 4c · boringcache automatic", job.fetch("label")
    assert_equal "#{NAME}-github-rolling", job.fetch("cache_scope")
    assert_empty job.fetch("continues")
    assert_empty job.fetch("secrets")
  end

  def test_prepared_command_runs_without_the_plan_or_an_adapter
    kase = catalog.find_case("demo/app")
    env = fixture_env.merge("BORINGCACHE_EMBEDDED_BIN" => "/bin", "BORINGCACHE_EMBEDDED_READ_ONLY" => "1", "DEMO_CACHE" => "real command")
    phase = Bench::PhaseRun.new(kase, kase.tool.lane(NAME), phase: "warm", scope: "#{NAME}-github-42", runner: "github",
                                 work_root: File.join(@root, "work"), results_dir: File.join(@root, "results"), env:)
    phase.prepare
    refute File.exist?(File.join(phase.build_dir, ".boringcache.toml"))
    refute phase.exported_env.key?("BENCH_BORINGCACHE")
    assert_equal "demo-app-#{NAME}-github-42", phase.exported_env.fetch("BORINGCACHE_CI_REF_NAME")
    assert_equal 0, phase.build
    assert_equal "real command", File.read(File.join(phase.build_dir, "upstream/out.txt")).strip
    refute File.exist?(env.fetch("STUB_LOG"))
  end

  def test_post_job_evidence_distinguishes_archives_fresh_units_and_compiler_requests
    archive = {schema: "ci_archive.v1", adapter: "cargo-git-db", lifecycle: {outcome: "hit"}}
    fresh = {operation: "cache_session_summary", unit_evidence: {counts: {scope: "cargo_units", up_to_date: 10}}}
    tool = {schema: "ci_tool_cache.v1", adapter: "sccache", lifecycle: {outcome: "used"},
            proxy: {hits: 1, misses: 0, errors: 0, writes: 0}}
    refute verified("warm", archive)
    assert verified("warm", archive, fresh)
    assert verified("warm", tool)
    refute verified("warm", tool.merge(adapter: "ccache"))
    refute verified("warm", tool.merge(proxy: tool[:proxy].merge(writes: 1)))
    refute verified("rolling", tool.merge(proxy: tool[:proxy].merge(errors: 1)))
    assert verified("rolling", tool.merge(proxy: tool[:proxy].merge(hits: 0, writes: 1)))
  end

  private
    def verified(phase, *events)
      write "trace", events.map(&:to_json).join("\n")
      env = { "STATE_trace" => File.join(@root, "trace"), "STATE_phase" => phase, "STATE_case" => "cargo/nushell" }
      _, status = Open3.capture2e(env, "node", File.join(Bench::ROOT, ".github/actions/automatic-evidence/verify.js"))
      status.success?
    end
end
