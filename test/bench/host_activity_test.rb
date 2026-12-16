require_relative "test_helper"

class HostActivityTest < Minitest::Test
  def test_linux_snapshot_skips_partitions_and_unavailable_pressure
    Dir.mktmpdir do |root|
      assert_nil Bench::HostActivity.snapshot(root)
      FileUtils.mkdir_p("#{root}/sys/block/sda/device")
      FileUtils.mkdir_p("#{root}/proc/pressure")
      File.write("#{root}/proc/stat", "cpu  1000 0 500 8000 200 0 0 300 0 0\n")
      File.write("#{root}/proc/pressure/io", "some avg10=0.20 avg60=0.15 avg300=0.15 total=1234\n")
      File.write("#{root}/proc/diskstats", "8 0 sda 100 0 2048 50 200 0 4096 80 0 1000 130\n8 1 sda1 90 0 2000 40 190 0 4000 70 0 900 110\n")
      sample = Bench::HostActivity.snapshot(root)
      assert_equal({ "sda" => [100, 2048, 200, 4096, 1000, 130] }, sample["disks"])
      assert_equal 1234, sample.dig("pressure", "io")
      assert_nil sample.dig("pressure", "memory")
      assert_equal [1000, 0, 500, 8000, 200, 0, 0, 300], sample["cpu"]
    end
  end

  def test_host_activity_between_phase_boundaries
    start = { "cpu" => [1000, 0, 500, 8000, 200, 0, 0, 300], "pressure" => { "io" => 0, "memory" => 0 },
              "disks" => { "sda" => [100, 2048, 200, 4096, 1000, 130], "nvme" => [10, 0, 10, 0, 100, 10] } }
    finish = { "cpu" => [1600, 0, 700, 8800, 400, 0, 0, 500], "pressure" => { "io" => 2_500_000, "memory" => 0 },
               "disks" => { "sda" => [300, 206848, 400, 413696, 4000, 25120], "nvme" => [20, 2048, 20, 0, 600, 20] } }
    measured = Bench::HostActivity.measure(start, finish, 10.0)
    assert_equal [10_000, 40, 10, 10, 25, 0], measured.values_at("interval_ms", "cpu_busy_percent", "cpu_iowait_percent", "cpu_steal_percent", "io_pressure_percent", "memory_pressure_percent")
    assert_equal [30, 21, 21, 10.1, 20, 2.5], measured.values_at("disk_busy_percent", "disk_read_iops", "disk_write_iops", "disk_read_mib_s", "disk_write_mib_s", "disk_mean_in_flight")
    assert_nil Bench::HostActivity.measure(start, finish, 0)
    assert_nil Bench::HostActivity.measure(nil, finish, 1)
    assert_equal 0, Bench::HostActivity.measure(start, start, 1)["disk_read_iops"]
    refute Bench::HostActivity.measure(finish, start, 10).key?("disk_read_iops")
    finish["disks"].delete("nvme")
    refute Bench::HostActivity.measure(start, finish, 10).key?("disk_busy_percent")
  end

  def test_legacy_session_totals_are_separate_from_timed_host_activity
    summary = { "machine" => { "activity" => { "scope" => "host", "interval_ms" => 2000, "disk_read_mb" => 51.2,
                                                "disk_written_mb" => 7, "disk_write_mib_s" => 3.45 } } }
    row = Bench::Observation.new("provider_reported" => { "cache_session_summary" => summary }).to_h
    refute row.key?("activity")
    assert_equal 25.6, row.dig("session_activity", "disk_read_mib_s")
    assert_equal 3.45, row.dig("session_activity", "disk_write_mib_s")
    assert row.dig("session_activity", "derived_mib_s")
    refute row["session_activity"].key?("disk_read_iops")
  end

  def test_caller_metrics_and_cache_activity_do_not_disclose_raw_keys
    summary = { "classification" => { "cache_temperature" => { "hits" => 0, "misses" => 2, "errors" => -1 } },
                "proxy" => { "storage_download_max_observed_in_flight" => 4, "storage_download_max_concurrency" => 8 },
                "phases" => { "download_duration_ms" => 120, "other" => 123 } }
    record = { "provider_reported" => { "cache_session_summary" => summary }, "cache_restore_tracked" => true,
               "cache_restored_key" => "private-key", "observed" => { "runner_machine" => { "cores" => 4 } } }
    row = Bench::Observation.new(record).to_h
    assert_equal "caller", row["host_role"]
    assert_equal true, row["restored_key_present"]
    refute_includes row.to_json, "private-key"
    assert_equal({ "hits" => 0, "misses" => 2 }, row["cache"])
    assert_equal({ "download_duration_ms" => 120 }, row["phase_ms"])
    assert_equal({ "storage_download_max_observed_in_flight" => 4 }, row["peak_transfers"])
    refute row.key?("activity")
  end
end
