module Bench
  class HostActivity
    PRESSURES = %w[cpu memory io].freeze
    DISK_FIELDS = [3, 5, 7, 9, 12, 13].freeze

    def self.snapshot(root = "")
      return unless File.directory?("#{root}/proc/pressure") || File.file?("#{root}/proc/stat")

      cpu = read("#{root}/proc/stat") { it.gets }&.split
      cpu = cpu&.first == "cpu" ? counters(cpu[1, 8]) : nil
      disks = read("#{root}/proc/diskstats") do |file|
        file.each_line.filter_map do |line|
          fields = line.split
          name = fields[2]
          next unless name && File.exist?("#{root}/sys/block/#{name}/device")

          values = counters(fields.values_at(*DISK_FIELDS))
          [name, values] if values
        end.to_h
      end
      pressure = PRESSURES.to_h do |kind|
        [kind, read("#{root}/proc/pressure/#{kind}") { it.gets }&.match(/\Asome .*\btotal=(\d+)/)&.[](1)&.to_i]
      end
      { "cpu" => cpu, "disks" => disks, "pressure" => pressure }
    end

    def self.read(path)
      File.open(path) { yield it }
    rescue SystemCallError, IOError
      nil
    end

    def self.counters(fields)
      values = fields.map { Integer(it, 10, exception: false) }
      values if values.all? { it && it >= 0 }
    end

    def self.measure(before, after, seconds)
      return unless before.is_a?(Hash) && after.is_a?(Hash) && seconds.positive?

      new(before, after, seconds).measure
    end

    def initialize(before, after, seconds)
      @before, @after, @seconds = before, after, seconds
    end

    def measure
      metrics = cpu.merge(disks, pressure)
      { "scope" => "host", "interval_ms" => (@seconds * 1000).round, **metrics } if metrics.any?
    end

    private
      def delta(start, finish, size)
        return unless [start, finish].all? { |row| row.is_a?(Array) && row.size == size && row.all? { it.is_a?(Integer) && it >= 0 } }

        values = finish.zip(start).map { |a, b| a - b }
        values if values.min >= 0
      end

      def percentage(value, total)
        (100.0 * value / total).clamp(0, 100).round(1)
      end

      def cpu
        ticks = delta(@before["cpu"], @after["cpu"], 8)
        return {} unless ticks && ticks.sum.positive?

        total = ticks.sum
        { "cpu_busy_percent" => percentage(total - ticks[3] - ticks[4] - ticks[7], total),
          "cpu_iowait_percent" => percentage(ticks[4], total), "cpu_steal_percent" => percentage(ticks[7], total) }
      end

      def pressure
        before, after = @before["pressure"], @after["pressure"]
        return {} unless before.is_a?(Hash) && after.is_a?(Hash)

        PRESSURES.filter_map do |kind|
          elapsed = delta([before[kind]], [after[kind]], 1)
          ["#{kind}_pressure_percent", percentage(elapsed.first, @seconds * 1_000_000)] if elapsed
        end.to_h
      end

      def disks
        before, after = @before["disks"], @after["disks"]
        return {} unless before.is_a?(Hash) && after.is_a?(Hash) && before.any? && before.keys.sort == after.keys.sort

        rows = before.map { |name, values| delta(values, after[name], DISK_FIELDS.size) }
        return {} unless rows.all?

        reads, read_sectors, writes, write_sectors, _, weighted = rows.transpose.map(&:sum)
        { "disk_read_iops" => (reads.to_f / @seconds).round(1), "disk_write_iops" => (writes.to_f / @seconds).round(1),
          "disk_read_mib_s" => (read_sectors / 2048.0 / @seconds).round(1), "disk_write_mib_s" => (write_sectors / 2048.0 / @seconds).round(1),
          "disk_busy_percent" => percentage(rows.map { it[4] }.max, @seconds * 1000),
          "disk_mean_in_flight" => (weighted / (@seconds * 1000.0)).round(1) }
      end
  end
end
