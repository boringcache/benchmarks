module Bench
  class Case
    attr_reader :tool, :dir

    def initialize(tool, dir)
      @tool = tool
      @dir = dir
    end

    def name
      File.basename(dir)
    end

    def id
      "#{tool.name}/#{name}"
    end

    def project
      config.fetch("project", name)
    end

    def repo
      config["repo"]
    end

    def upstream
      config["upstream"]
    end

    def branch
      config["branch"]
    end

    def start_sha
      config["start_sha"]
    end

    def rolling_series
      config["rolling_series"]
    end

    def rolling_stride
      config["rolling_stride"]
    end

    def prepare
      config.fetch("prepare", [])
    end

    def setup
      config.fetch("setup", [])
    end

    def setups(lane)
      [*setup, *lane.setup].uniq
    end

    def check
      config.fetch("check", "")
    end

    def runs
      configured = config.fetch("runs", {})
      automatic = tool.lanes.find(&:automatic?)
      return configured unless automatic

      runners = Array(configured[automatic_source]).reject { it == "local" || sample?(automatic_source, it) }
      runners.empty? ? configured : configured.merge(automatic.name => runners)
    end

    def script
      config["script"]
    end

    def nightly
      config.fetch("nightly", {})
    end

    def samples
      config.fetch("samples", {})
    end

    def sample?(lane_name, runner)
      samples.is_a?(Hash) && Array(samples[lane_name]).include?(runner)
    end

    def nightly?(lane_name, runner)
      nightly.is_a?(Hash) && Array(nightly[lane_name]).include?(runner)
    end

    def directory
      config.fetch("directory", ".")
    end

    def shared
      config.fetch("shared", [])
    end

    def exclude
      config.fetch("exclude", [])
    end

    def cached_paths(lane)
      plan = TomlRB.load_file(plan_path(lane))
      paths = env("BENCH_DIR" => "")
      plan.fetch("entries", {}).values.filter_map do |entry|
        if entry["path"]
          Pathname(entry["path"]).cleanpath.to_s
        elsif paths[entry["path-env"]]
          paths[entry["path-env"]].delete_prefix("/")
        end
      end
    end

    def env(source)
      Bench.interpolate(config.fetch("env", {}), source)
    end

    def mise_path
      File.join(dir, "mise.toml")
    end

    def plan_path(lane)
      lane = tool.lane(automatic_source) if lane.automatic?
      File.join(dir, lane.plan_dir, ".boringcache.toml")
    end

    def overlay_dir
      File.join(dir, "overlay")
    end

    def clone_url
      repo.include?("://") || repo.start_with?("/") ? repo : "https://github.com/#{repo}.git"
    end

    private
      def automatic_source
        @automatic_source ||= config.fetch("runs", {}).keys.find do |name|
          lane = tool.lanes.find { it.name == name }
          lane&.boringcache? && !lane.automatic? && !lane.reads && !lane.machine && !lane.experimental?
        end
      end

      def config
        @config ||= TomlRB.load_file(File.join(dir, "case.toml"))
      end
  end
end
