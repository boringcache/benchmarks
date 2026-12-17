module Bench
  class PhaseRun
    PLAN_CAPABILITIES = %w[tool-cache mount-cache].freeze
    PLAN_SETTINGS = %w[target-budget].freeze

    STATE = ".bench-state.json"
    TIMER = "restore, build, save; post-job saves in post_job_save_seconds"

    attr_reader :kase, :lane, :phase, :runner, :scope, :cache_scope, :seed_scope, :sha, :step

    def self.resume(kase, lane, work_root:, results_dir:, env: ENV)
      state = JSON.parse(File.read(File.join(work_root, kase.tool.name, kase.name, STATE)))
      new(kase, lane, phase: state["phase"], runner: state["runner"], scope: state["scope"], cache_scope: state["cache_scope"],
                      seed_scope: state["seed_scope"], sha: state["sha"], step: state["step"], work_root:, results_dir:, env:)
    end

    def initialize(kase, lane, phase:, runner:, scope:, work_root:, results_dir:, cache_scope: nil, seed_scope: nil, sha: kase.start_sha, step: nil, env: ENV)
      @kase = kase
      @lane = lane
      @phase = phase
      @runner = runner
      @scope = scope
      @cache_scope = cache_scope || scope
      @seed_scope = seed_scope
      @work_root = work_root
      @results_dir = results_dir
      @sha = sha
      @step = step
      @env = env
    end

    def call
      prepare
      start
      record(build)
    end

    def prepare
      raise Error, "#{kase.id}: cold cannot be retried within a run because its cache scope may already hold data; dispatch a fresh run" if phase == "cold" && @env["GITHUB_RUN_ATTEMPT"].to_i > 1

      workspace.prepare(sha)
      FileUtils.mkdir_p(File.dirname(record_path))
      [*kase.prepare, *lane.prepare(phase)].each { shell(it) or raise Error, "#{kase.id}: prepare failed: #{it}" }
      workspace.finish_preparation
      save_state
    end

    def probe
      FileUtils.mkdir_p(workspace.dir)
      lane.probe.each { shell(it) or raise Error, "#{kase.id} #{lane.name}: probe failed: #{it}" }
    end

    def start
      save_state("host" => HostActivity.snapshot, "monotonic" => Process.clock_gettime(Process::CLOCK_MONOTONIC), "started_at" => Time.now.utc.iso8601)
    end

    def build
      if lane.automatic?
        expected = phase == "warm" ? "1" : "0"
        raise Error, "Expected One in CI mode with read-only=#{expected}" unless environment["BORINGCACHE_EMBEDDED_READ_ONLY"] == expected && !environment["BORINGCACHE_EMBEDDED_BIN"].to_s.empty?
        raise Error, "Unexpected project cache plan" if File.exist?(File.join(build_dir, ".boringcache.toml"))
      end
      return $?&.exitstatus || 127 unless seed && system(environment, *command, chdir: build_dir)

      lane.finish(phase).all? { shell(it, chdir: build_dir) } ? 0 : 1
    end

    def record(exit_status)
      seconds = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - state.fetch("monotonic")).round(3)
      @host_activity = HostActivity.measure(state["host"], HostActivity.snapshot, seconds)
      write_record(started_at: state.fetch("started_at"), seconds:, exit_status:)
    end

    def record_missing(job, outcome)
      persist_record(record_identity.merge(
        "outcome" => outcome, "seconds" => nil, "exit_status" => nil, "output_ok" => nil,
        "started_at" => job.fetch("assigned_at") || job.fetch("created_at"),
        "evidence" => File.exist?(evidence_path) ? [File.basename(evidence_path)] : [],
        "harness" => { "commit" => harness_commit }.compact,
        **job.reject { |key, _| key == "assigned_at" || key == "created_at" }
      ))
    end

    def record_path
      File.join(@results_dir, kase.tool.name, kase.name, scope, "#{[lane.name, runner, phase, step, rolling_run, retry_suffix].compact.join("-")}.json")
    end

    def build_dir
      File.join(workspace.dir, kase.directory)
    end

    def exported_env
      environment.reject { |key, value| @env[key] == value }
    end

    def dockerfile
      file = adapter.fetch("command").each_cons(2).find { |flag, _| %w[--file -f].include?(flag) }&.last
      File.expand_path(file, workspace.dir) if file
    end

    def cache_dance_map(root)
      return {} unless dockerfile && File.exist?(dockerfile)

      arch = { "x86_64" => "amd64", "aarch64" => "arm64", "arm64" => "arm64" }.fetch(Etc.uname[:machine])
      platform = { "TARGETPLATFORM" => "linux/#{arch}", "TARGETARCH" => arch, "TARGETOS" => "linux" }
      cache_dance_sources.flat_map do |source, args|
        defaults = source.scan(/^\s*ARG\s+(\w+)=([^\s]+)\s*$/).to_h
        variables = defaults.merge(platform).merge(args.compact)
        source.lines.grep_v(/\A\s*#/).join.scan(/--mount=(\S+)/).flatten.filter_map do |mount|
          options = mount.split(",").to_h { [*it.split("=", 2), nil].first(2) }
          next unless options["type"] == "cache"

          options.values_at("id", "target", "dst", "destination").compact.first&.gsub(/\$\{?(\w+)\}?/) do
            variables.fetch($1) { raise Error, "cache-dance cannot resolve mount variable #{$1}" }
          end
        end
      end.uniq.to_h { [File.join(root, it), { "id" => it, "target" => "/var/cache-target" }] }
    end

    def prune_cache_dance(root)
      keep = cache_dance_map(root).keys.map { File.expand_path(it) }
      return [] if keep.empty? || !File.directory?(root)

      stale = []
      visit = lambda do |dir|
        Dir.children(dir).sort.each do |name|
          path = File.join(dir, name)
          next if keep.include?(path)

          if File.directory?(path) && !File.symlink?(path) && keep.any? { it.start_with?("#{path}/") }
            visit.(path)
          else
            stale << path
          end
        end
      end
      visit.(File.expand_path(root))
      stale.each { FileUtils.rm_rf(it) }
    end

    def cache_paths
      paths = [*lane.paths, *kase.shared].map { File.expand_path(it, workspace.dir) }
      paths.empty? ? paths : paths + kase.exclude.map { "!#{File.expand_path(it, workspace.dir)}" }
    end

    private
      def cache_dance_sources
        return [[File.read(dockerfile), {}]] unless adapter.fetch("command").include?("bake")

        JSON.parse(File.read(dockerfile)).fetch("target").values.map do |target|
          source = target["dockerfile-inline"] || File.read(File.expand_path(
            target.fetch("dockerfile", "Dockerfile"), File.expand_path(target.fetch("context", "."), workspace.dir)
          ))
          [source, target.fetch("args", {})]
        end
      end

      def retry_suffix
        "attempt-#{attempt}" if attempt.to_i > 1
      end

      def rolling_run
        @env["GITHUB_RUN_ID"] if phase == "rolling"
      end

      def attempt
        @env["GITHUB_RUN_ATTEMPT"]&.to_i
      end

      def workspace
        @workspace ||= Workspace.new(kase, lane:, scope: cache_scope, root: @work_root)
      end

      def state
        @state ||= JSON.parse(File.read(state_path))
      end

      def save_state(extra = {})
        @state = { "phase" => phase, "runner" => runner, "scope" => scope, "cache_scope" => cache_scope, **({ "seed_scope" => seed_scope } if seed_scope),
                   "sha" => sha, "step" => step, **extra }
        File.write(state_path, JSON.generate(@state))
      end

      def state_path
        File.join(workspace.dir, STATE)
      end

      def seed
        return true unless seed_scope

        plans = [workspace.plan_path, File.join(build_dir, ".boringcache.toml")].uniq.select { File.exist?(it) }
        own = plans.to_h { [it, File.read(it)] }
        seeded = TomlRB.dump(Workspace.scope_plan(TomlRB.load_file(kase.plan_path(lane)), seed_scope))
        plans.each { File.write(it, seeded) }
        system(environment, "boringcache", kase.tool.name, *lane.cli_args, "--phase", "restore", chdir: build_dir)
      ensure
        own&.each { |path, body| File.write(path, body) }
      end

      def command
        return kase.script || adapter.fetch("command") if lane.automatic?
        return [*lane.wrap(phase, environment), *kase.script] if kase.script
        return [*lane.wrap(phase, environment), *lane_program, *lane.args(phase, environment)] unless lane.boringcache?
        return ["boringcache", kase.tool.name, *lane.cli_args, *read_only] unless lane.phases?

        restore, save = %w[restore save].map { Shellwords.join(["boringcache", kase.tool.name, *lane.cli_args, "--phase", it]) }
        ["bash", "-c", [restore, Shellwords.join(adapter.fetch("command")), (save unless read_only)].compact.join(" && ")]
      end

      def read_only
        "--read-only" if phase == "warm" || lane.reads
      end

      def lane_program
        plan_command = adapter.fetch("command")
        return plan_command unless lane.program
        prefix = plan_command.first(lane.replaces.size)
        raise Error, "#{lane.name} replaces #{lane.replaces.join(" ")} but the plan runs #{prefix.join(" ")}" unless lane.replaces.any? && prefix == lane.replaces

        [*lane.program, *plan_command.drop(lane.replaces.size)]
      end

      def adapter
        @adapter ||= begin
          plan = TomlRB.load_file(workspace.command_path)
          plan.dig("adapters", kase.tool.name) ||
            (plan.dig("profiles", "build") if kase.tool.name == "run") or
            raise Error, "#{kase.id}: #{kase.plan_path(lane)} has no [adapters.#{kase.tool.name}]"
        end
      end

      def environment
        @environment ||= begin
          base = @env.to_h.merge(kase.tool.catalog.runner_env(runner), "BENCH_ROOT" => kase.tool.catalog.root, "BENCH_CASE" => kase.id, "BENCH_LANE" => lane.name, "BENCH_DIR" => workspace.dir, "BENCH_SCOPE" => "#{kase.tool.name}-#{kase.name}-#{cache_scope}")
          shared = base.merge(kase.env(base))
          if lane.automatic?
            shared["PATH"] = base.fetch("PATH") if base["BORINGCACHE_EMBEDDED_BIN"]
            shared.merge!(automatic_context(shared))
          end
          shared.merge(lane.env(phase, shared), lane.boringcache? ? { "BORINGCACHE_OBSERVABILITY_JSONL_PATH" => evidence_path, **script_boringcache } : {})
        end
      end

      def automatic_context(shared)
        branch = shared.fetch("BENCH_SCOPE")
        context = {
          "BORINGCACHE_CI_PROVIDER" => "github-actions",
          "BORINGCACHE_CI_RUN_ID" => shared["GITHUB_RUN_ID"],
          "BORINGCACHE_CI_RUN_ATTEMPT" => shared["GITHUB_RUN_ATTEMPT"],
          "BORINGCACHE_CI_REPOSITORY" => shared["GITHUB_REPOSITORY"],
          "BORINGCACHE_CI_REF_TYPE" => "branch",
          "BORINGCACHE_CI_REF_NAME" => branch,
          "BORINGCACHE_CI_REF" => "refs/heads/#{branch}",
          "BORINGCACHE_CI_SHA" => sha
        }.compact
        if kase.tool.name == "docker" && shared["RUNNER_ENVIRONMENT"] == "github-hosted" && shared["RUNNER_OS"] == "Linux"
          context["BORINGCACHE_EPHEMERAL_PRIVILEGED_RUNNER"] = "1"
        end
        context
      end

      def script_boringcache
        return {} unless kase.script && !lane.automatic?

        { "BENCH_BORINGCACHE" => Shellwords.join(["boringcache", kase.tool.name, *lane.cli_args, *read_only]) }
      end

      def shell(command, chdir: workspace.dir)
        system(environment, "bash", "-c", command, chdir:)
      end

      def output_ok(exit_status)
        return false unless exit_status.zero?

        kase.check.empty? ? nil : shell(kase.check)
      end

      def evidence_path
        record_path.sub(/\.json\z/, ".boringcache.jsonl")
      end

      def record_identity
        {
          "adapter_command" => kase.tool.name,
          "case" => kase.name,
          "lane" => lane.name,
          "provider" => lane.provider,
          "level" => lane.level,
          "runner" => runner,
          "runner_label" => kase.tool.catalog.runner_label(runner),
          "machine" => lane.machine || kase.tool.catalog.runner_machine(runner),
          "phase" => phase,
          "step" => step,
          "scope" => scope,
          "cache_scope" => cache_scope,
          "cache_seeded" => (cache_scope != scope && !lane.reads if phase == "rolling"),
          **({ "seed_scope" => seed_scope } if seed_scope),
          **({ "read_only" => true } if lane.reads),
          **({ "cache_source" => JSON.parse(@env.fetch("BENCH_CACHE_SOURCE")) } if phase == "sample" && lane.reads && @env["BENCH_CACHE_SOURCE"]),
          "repo" => kase.repo,
          **({ "upstream_workflow" => kase.upstream.fetch("workflow"), "upstream_job" => kase.upstream.fetch("job") } if kase.upstream),
          "sha" => sha,
          "cache_save_timing" => lane.cache_save_timing,
          **({ "experimental" => true } if lane.experimental?),
          **({ "cadence" => @env["BENCH_CADENCE"] } unless @env["BENCH_CADENCE"].to_s.empty?),
          "run_url" => run_url,
          "attempt" => attempt
        }
      end

      def write_record(started_at:, seconds:, exit_status:)
        persist_record(record_identity.merge(
          "capabilities" => lane.capabilities.reject { PLAN_CAPABILITIES.include?(it) && !adapter[it] },
          "cache_restored_key" => (@env["BENCH_CACHE_RESTORED_KEY"] unless @env["BENCH_CACHE_RESTORED_KEY"].to_s.empty?),
          **({ "cache_restore_tracked" => true } if @env["BENCH_CACHE_RESTORE_TRACKED"] == "true"),
          "seconds" => seconds,
          "exit_status" => exit_status,
          **({ "outcome" => "timeout" } if exit_status == 124),
          "output_ok" => output_ok(exit_status),
          "provider_reported" => provider_reported,
          **({ "builder_setup" => managed_builder_setup } if managed_builder_setup),
          "observed" => observed,
          "evidence" => File.exist?(evidence_path) ? [File.basename(evidence_path)] : [],
          "versions" => { "boringcache" => boringcache_version, "boringcache_release" => (@env["BENCH_CLI_RELEASE"] if boringcache_version) }.compact,
          **({ "product_env" => product_env } if product_env),
          **({ "plan_settings" => plan_settings } if plan_settings),
          **({ "product_args" => lane.cli_args } if lane.boringcache? && lane.cli_args.any?),
          "harness" => { "commit" => harness_commit, "timer" => TIMER }.compact,
          "started_at" => started_at
        ))
      end

      def persist_record(record)
        FileUtils.mkdir_p(File.dirname(record_path))
        File.write(record_path, JSON.pretty_generate(record) + "\n")
        record
      end

      def product_env
        return unless lane.boringcache?

        lane.env(phase, environment).select { |key, _| key.start_with?("BORINGCACHE_") }
          .merge(@env.slice("BORINGCACHE_BLOB_READ_CACHE_MAX_BYTES")).then { it unless it.empty? }
      end

      def plan_settings
        return if lane.automatic?

        adapter.slice(*PLAN_SETTINGS).then { it unless it.empty? } if lane.boringcache?
      end

      def provider_reported
        { "cache_session_summary" => session_summary }.compact
      end

      def observed
        machine = { (lane.machine ? "runner_machine" : "machine") => { "cpu" => cpu_model, "cores" => Etc.nprocessors, "memory_mb" => memory_mb, "activity" => @host_activity, **disk }.compact,
                    "remote_machine" => remote_machine }.compact
        return machine unless kase.tool.name == "docker"

        { **machine, "image_platform" => image_platform, "image_publication" => image_publication, "buildx_builder" => buildx_builder }.compact
      end

      def image_publication
        command = adapter.fetch("command")
        return unless command.include?("--push")

        metadata = command.each_cons(2).find { |flag, _| flag == "--metadata-file" }&.last
        tag = command.each_cons(2).find { |flag, _| %w[--tag -t].include?(flag) }&.last
        return unless metadata

        path = File.expand_path(metadata, build_dir)
        return unless File.file?(path)

        result = JSON.parse(File.read(path))
        return { "tag" => tag, "digest" => result.fetch("containerimage.digest") } if tag

        targets = File.join(workspace.dir, "overlay/bake-images.json")
        return unless File.file?(targets)

        { "targets" => JSON.parse(File.read(targets)).to_h do |target, image|
          [target, { "tag" => image, "digest" => result.fetch(target).fetch("containerimage.digest") }]
        end }
      rescue JSON::ParserError, KeyError
        nil
      end

      def cpu_model
        if Gem.win_platform?
          output, status = Open3.capture2("pwsh", "-NoLogo", "-NoProfile", "-Command", "(Get-CimInstance Win32_Processor | Select-Object -First 1).Name")
          return output.strip if status.success? && !output.strip.empty?
        end

        lscpu = (Open3.capture2("lscpu").first rescue "")[/^Model name:\s*(.+)$/, 1]
        cpuinfo = File.exist?("/proc/cpuinfo") ? File.read("/proc/cpuinfo")[/^model name\s*:\s*(.+)$/, 1] : nil
        sysctl = (Open3.capture2("sysctl", "-n", "machdep.cpu.brand_string").first rescue "") unless lscpu || cpuinfo
        [lscpu, cpuinfo, sysctl].map { it.to_s.strip }.find { !it.empty? && it != "-" }
      end

      def memory_mb
        if File.exist?("/proc/meminfo")
          kilobytes = File.read("/proc/meminfo")[/^MemTotal:\s+(\d+) kB$/, 1]
          return kilobytes.to_i / 1024 if kilobytes
        end
        bytes = (Open3.capture2("sysctl", "-n", "hw.memsize").first rescue "").strip
        bytes.match?(/\A\d+\z/) ? bytes.to_i / 1024 / 1024 : nil
      end

      def disk
        output, status = Open3.capture2("df", "-Pk", workspace.dir)
        return {} unless status.success?

        total, available = output.lines.last.split.values_at(1, 3).map { it.to_i / 1024 / 1024 }
        { "disk_gb" => total, "disk_free_gb" => available }
      rescue Errno::ENOENT
        {}
      end

      def remote_machine
        path = @env["BENCH_REMOTE_MACHINE"].to_s
        JSON.parse(File.read(path)) if !path.empty? && File.file?(path)
      rescue JSON::ParserError
        nil
      end

      def image_platform
        path = File.join(workspace.dir, "overlay/image-platform.txt")
        return File.read(path).strip if File.file?(path)
        tag = adapter.fetch("command").each_cons(2).find { |flag, _| %w[--tag -t].include?(flag) }&.last
        return unless tag

        output, _, status = Open3.capture3(environment, "docker", "image", "inspect", "--format", "{{.Os}}/{{.Architecture}}", tag)
        output.strip if status.success?
      rescue Errno::ENOENT
        nil
      end

      def managed_builder_setup
        return @managed_builder_setup if defined?(@managed_builder_setup)
        return @managed_builder_setup = nil unless File.exist?(evidence_path)

        startups = File.foreach(evidence_path).filter_map { JSON.parse(it) rescue nil }.select { it["operation"] == "managed_buildkit_startup" && it["duration_ms"] }
        @managed_builder_setup = if startups.any?
          { "seconds" => (startups.sum { it["duration_ms"] } / 1000.0).round(3),
            "image_pull_seconds" => (startups.sum { it.dig("lifecycle", "image_pull_ms").to_i } / 1000.0).round(3),
            "outcomes" => startups.map { it.dig("lifecycle", "outcome") }.compact,
            "timed" => true }
        end
      end

      def session_summary
        return unless File.exist?(evidence_path)

        File.foreach(evidence_path).filter_map { JSON.parse(it) rescue nil }.reverse.find { it["operation"] == "cache_session_summary" }
      end

      def buildx_builder
        return if lane.boringcache? || lane.program

        output, status = Open3.capture2e(environment, "docker", "buildx", "inspect")
        return unless status.success?

        header, nodes = output.split(/^Nodes:\n/, 2)
        { "name" => header[/^Name:\s*(.+)$/, 1], "driver" => header[/^Driver:\s*(.+)$/, 1],
          "nodes" => nodes.to_s.scan(/^Name:\s*(.+)\nEndpoint:\s*(.+)$/).map { |name, endpoint| { "name" => name.strip, "endpoint" => endpoint.strip } } }
      rescue Errno::ENOENT
        nil
      end

      def boringcache_version
        output, status = Open3.capture2("boringcache", "--version")
        output.split.last if status.success?
      rescue Errno::ENOENT
        nil
      end

      def harness_commit
        return @env["GITHUB_SHA"] if @env["GITHUB_SHA"]

        output, _, status = Open3.capture3("git", "rev-parse", "HEAD", chdir: kase.tool.catalog.root)
        output.strip if status.success?
      rescue Errno::ENOENT
        nil
      end

      def run_url
        "#{@env.fetch("GITHUB_SERVER_URL", "https://github.com")}/#{@env["GITHUB_REPOSITORY"]}/actions/runs/#{@env["GITHUB_RUN_ID"]}" if @env["GITHUB_RUN_ID"]
      end
  end
end
