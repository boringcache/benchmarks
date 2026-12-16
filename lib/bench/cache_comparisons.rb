module Bench
  class CacheComparisons
    WORKLOAD = %w[adapter_command case runner machine].freeze
    MATCH = %w[step sha attempt cpu cores memory_mb disk_gb cache_seeded cache_save_timing boringcache].freeze

    def initialize(rows)
      @rows = rows
    end

    def summaries
      @rows.select { eligible?(it) }.group_by { it.values_at(*WORKLOAD) }.filter_map do |workload, rows|
        pairs = rows.group_by { [it["run_urls"].first, *it.values_at(*MATCH)] }.values.filter_map do |group|
          group.sort_by { it["level"] } if group.map { it["level"] }.sort == %w[base plus]
        end
        next if pairs.empty?

        usable = pairs.select { |pair| pair.all? { timed?(it) } }
        ratios = usable.group_by { |base, _| base["sha"] }.values.map do |samples|
          median(samples.map { |base, plus| plus["median_seconds"].to_f / base["median_seconds"] })
        end
        WORKLOAD.zip(workload).to_h.merge(
          "paired_attempts" => pairs.size, "timed_pairs" => usable.size,
          "base_failed" => pairs.count { |base, _| base["failed"].positive? },
          "plus_failed" => pairs.count { |_, plus| plus["failed"].positive? },
          "timed_revisions" => ratios.size, "plus_faster_revisions" => ratios.count { it < 1 },
          "median_plus_over_base" => median(ratios)&.round(4)
        )
      end.sort_by { it.values_at(*WORKLOAD) }
    end

    private
      def eligible?(row)
        tool = row["adapter_command"]
        lane = { "base" => "boringcache-#{tool}", "plus" => "boringcache-#{tool}-plus" }[row["level"]]
        row["phase"] == "rolling" && row["step"].to_i.positive? && lane && row["lane"] == lane &&
          row["samples"] == 1 && row["run_urls"]&.size == 1 &&
          %w[cpu machine cores sha boringcache runner].all? { |field| !row[field].to_s.empty? }
      end

      def timed?(row)
        row["failed"].zero? && row["seed_failed"].zero? && row["median_seconds"].to_f.positive?
      end

      def median(values)
        return if values.empty?

        ordered = values.sort
        (ordered[(ordered.size - 1) / 2] + ordered[ordered.size / 2]) / 2.0
      end
  end
end
