module Bench
  class Catalog
    attr_reader :root

    def initialize(root = ROOT)
      @root = root
    end

    def runners
      @runners ||= read("runners.toml")
    end

    def runner_label(key)
      runners.dig(key, "label") or raise Error, "unknown runner #{key.inspect}"
    end

    def runner_machine(key)
      runners.dig(key, "machine") or raise Error, "runner #{key.inspect} has no machine"
    end

    def runner_env(key)
      runners.dig(key, "env") || {}
    end

    def versions
      @versions ||= read("versions.toml")
    end

    def case_cli(kase)
      versions.fetch("cases", {})[kase.id]
    end

    def tools
      @tools ||= Dir.glob(File.join(root, "tools", "*", "tool.toml")).sort.map { Tool.new(self, File.dirname(it)) }
    end

    def tool(name)
      tools.find { it.name == name } or raise Error, "unknown tool #{name.inspect}"
    end

    def cases
      tools.flat_map(&:cases)
    end

    def release_cases
      entries = read("release.toml")["tools"]
      unless entries.is_a?(Hash) && !entries.empty? && entries.keys.sort == tools.map(&:name).sort
        raise Error, "release.toml must select one project for every tool"
      end
      entries.each do |name, entry|
        unless entry.is_a?(Hash) && entry.keys.sort == %w[lane project runner] && entry.values.all? { it.is_a?(String) && !it.empty? }
          raise Error, "release.toml: #{name} needs a project, lane and runner"
        end
        kase = find_case("#{name}/#{entry.fetch('project')}")
        lane = kase.tool.lanes.find { it.name == entry.fetch("lane") }
        runner = entry.fetch("runner")
        unless lane&.boringcache? && !lane.experimental? && !lane.reads && runner != "local" &&
            runners.key?(runner) && !runners.fetch(runner)["qualification"] &&
            Array(kase.runs[lane.name]).include?(runner) && !kase.sample?(lane.name, runner)
          raise Error, "release.toml: #{kase.id} needs one maintained BoringCache lane on a hosted fresh runner"
        end
      end
      entries
    end

    def rolling
      @rolling ||= read("rolling.toml").flat_map { |tool_name, projects| Array(projects).map { [tool(tool_name), it] } }
    end

    def project_cases(name, tool: nil)
      return [find_case(name)] if name.to_s.include?("/")

      matches = cases.select { it.project.casecmp?(name.to_s) && (tool.nil? || it.tool.matches?(tool)) }
      matches.empty? ? raise(Error, "no cases for project #{name.inspect}#{" and tool #{tool.inspect}" if tool}") : matches
    end

    def find_case(id)
      tool_name, case_name = id.to_s.split("/", 2)
      tool(tool_name).find_case(case_name)
    end

    private
      def read(name)
        path = File.join(root, name)
        File.exist?(path) ? TomlRB.load_file(path) : {}
      end
  end
end
