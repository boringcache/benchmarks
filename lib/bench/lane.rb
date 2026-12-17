module Bench
  class Lane
    SETUPS = %w[buildx actions-runtime cache-dance namespace-cache blacksmith-builder ghcr depot vercel namespace nsc hetzner scaleway nix cachix nativelink bitrise kache mbx].freeze

    attr_reader :tool, :path

    def initialize(tool, path)
      @tool = tool
      @path = path
    end

    def name
      File.basename(path, ".toml")
    end

    def provider
      config["provider"]
    end

    def boringcache?
      provider == "boringcache"
    end

    def automatic?
      name == "boringcache-automatic"
    end

    def label
      return name unless boringcache?

      config["label"] || ["boringcache", ("plus" if level == "plus")].compact.join(" ")
    end

    def cli_args
      config.fetch("cli_args", [])
    end

    def phases?
      config["phases"] == true
    end

    def experimental
      config["experimental"]
    end

    def experimental?
      experimental == true
    end

    def seed
      config["seed"]
    end

    def reads
      config["reads"]
    end

    def machine
      config["machine"]
    end

    def level
      config["level"]
    end

    def capabilities
      tool.levels.fetch(level, [])
    end

    def plan_dir
      config.fetch("plan", ".")
    end

    def actions_only?
      config.fetch("actions_only", false)
    end

    def paths
      config.fetch("paths", [])
    end

    def post_job_save
      config.fetch("post_job_save", [])
    end

    def cache_key_templates
      config.fetch("cache_keys", [])
    end

    def cache_keys(source = ENV)
      cache_key_templates.map { Bench.expand(it, source) }
    end

    def cache_save_timing
      post_job_save.empty? ? "in-phase" : "post-job"
    end

    def setup
      [*tool.setup, *Array(config["setup"])].uniq
    end

    def args(phase, source = ENV)
      (config.dig(phase, "args") || config.fetch("args", [])).map { Bench.expand(it, source) }
    end

    def program
      config["program"]
    end

    def replaces
      config.fetch("replaces", [])
    end

    def wrap(phase, source = ENV)
      (config.dig(phase, "wrap") || config.fetch("wrap", [])).map { Bench.expand(it, source) }
    end

    def prepare(phase)
      config.fetch("prepare", []) + (config.dig(phase, "prepare") || [])
    end

    def probe
      config.fetch("probe", [])
    end

    def finish(phase)
      config.fetch("finish", []) + (config.dig(phase, "finish") || [])
    end

    def secrets
      config.fetch("secrets", [])
    end

    def allowed_runners
      config["runners"]
    end

    def allows?(runner)
      return false if runner == "local" && actions_only?

      allowed_runners.nil? || allowed_runners.include?(runner)
    end

    def env(phase, source = ENV)
      Bench.interpolate(config.fetch("env", {}).merge(config.dig(phase, "env") || {}), source)
    end

    private
      def config
        @config ||= TomlRB.load_file(path)
      end
  end
end
