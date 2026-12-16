module Bench
  class Observation
    ACTIVITY = %w[interval_ms cpu_busy_percent cpu_iowait_percent cpu_steal_percent
                  disk_busy_percent disk_read_iops disk_write_iops disk_read_mib_s disk_write_mib_s
                  disk_mean_in_flight cpu_pressure_percent memory_pressure_percent io_pressure_percent].freeze
    STORAGE = %w[body_duration_ms_sum task_duration_ms_sum oci_engine_storage_get_body_duration_ms
                 oci_engine_storage_put_duration_ms oci_engine_local_spool_write_duration_ms].freeze
    PHASES = %w[archive_duration_ms upload_duration_ms download_duration_ms extract_duration_ms
                decode_extract_duration_ms metadata_apply_duration_ms promote_duration_ms].freeze
    CACHE = %w[hits misses errors writes].freeze
    PEAKS = %w[storage_download_max_observed_in_flight kv_demand_download_max_observed_in_flight].freeze
    IDENTITY = %w[adapter_command case lane level runner phase sha step attempt run_url started_at
                  cache_seeded machine exit_status output_ok job_conclusion outcome].freeze

    def initialize(record)
      @record = record
      @summary = record.dig("provider_reported", "cache_session_summary")
      @summary = {} unless @summary.is_a?(Hash)
    end

    def to_h
      measured = @record.fetch("observed", {})
      host = measured["machine"] || measured["runner_machine"] || {}
      restore = @record["cache_restore_tracked"] ? !@record["cache_restored_key"].to_s.empty? : nil
      classification = @summary["classification"]
      temperature = classification["cache_temperature"] if classification.is_a?(Hash)
      machine = @summary["machine"]
      session = activity(machine["activity"]) if machine.is_a?(Hash)
      {
        "schema" => "benchmark.observation.v1", **@record.slice(*IDENTITY),
        "host_role" => measured["runner_machine"] ? "caller" : "runner",
        "host" => host.slice("cpu", "cores", "memory_mb", "disk_gb", "disk_free_gb"),
        "activity" => activity(host["activity"]),
        "session_activity" => session,
        "boringcache" => @record.dig("versions", "boringcache_release") || @record.dig("versions", "boringcache"),
        "storage_ms" => metrics(@summary["storage"], STORAGE),
        "cache" => metrics(temperature, CACHE), "restored_key_present" => restore,
        "peak_transfers" => metrics(@summary["proxy"], PEAKS),
        "phase_ms" => metrics(@summary["phases"], PHASES),
        "session_ms" => number(@summary["duration_ms"]),
        "timed_seconds" => number(@record["seconds"]),
        "post_job_save_seconds" => number(@record["post_job_save_seconds"]),
        "builder_setup" => builder_setup
      }.compact
    end

    private
      def builder_setup
        setup = @record["builder_setup"]
        return unless setup.is_a?(Hash) && number(setup["seconds"])

        { "seconds" => setup["seconds"], "timed" => setup["timed"] == true }
      end

      def number(value)
        value if value.is_a?(Numeric) && value.finite? && value >= 0
      end

      def metrics(data, keys)
        return unless data.is_a?(Hash)

        values = data.slice(*keys).select { |_, value| number(value) }
        values if values.any?
      end

      def activity(data)
        return unless data.is_a?(Hash) && data["scope"] == "host"

        values = metrics(data, ACTIVITY)
        return unless values && values["interval_ms"]&.positive?

        { "disk_read_mib_s" => "disk_read_mb", "disk_write_mib_s" => "disk_written_mb" }.each do |rate, total|
          next if values.key?(rate) || !number(data[total])

          values[rate] = (data[total] * 1000.0 / values["interval_ms"]).round(1)
          values["derived_mib_s"] = true
        end
        values.merge("scope" => "host")
      end
  end
end
