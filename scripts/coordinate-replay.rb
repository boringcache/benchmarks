require "fileutils"
require "json"
require "open3"

def gh(*args, retries: 0)
  loop do
    output, error, status = Open3.capture3("gh", *args)
    return output if status.success?
    abort "gh #{args.first}: #{error.strip}" if retries.zero? || !error.match?(/HTTP (404|429|50[0-9])/)
    retries -= 1
    sleep 5
  end
end

def api(path, *args, input: nil, retries: 0)
  if input
    output, error, status = Open3.capture3("gh", "api", path, *args, "--input", "-", stdin_data: JSON.generate(input))
    abort "GitHub API dispatch failed: #{error.strip}" unless status.success?
    return JSON.parse(output)
  end
  JSON.parse(gh("api", path, *args, retries: retries))
end

project = ARGV.fetch(0)
abort "Unknown replay case" unless %w[activepieces firecrawl formbricks n8n tracecat trigger-dev].include?(project)
repo = ENV.fetch("GITHUB_REPOSITORY")
workflow = "repos/#{repo}/actions/workflows/project.yml"
branch = "benchmark-activepieces-staging"
harness = ENV.fetch("REPLAY_HARNESS")

revisions = File.readlines("tools/docker/#{project}/replay-revisions.txt", chomp: true)
abort "Expected three distinct source revisions" unless revisions.size == 3 && revisions.uniq == revisions
listed = api("#{workflow}/runs", "--method", "GET", "-f", "branch=#{branch}", "-f", "per_page=100").fetch("workflow_runs")
FileUtils.mkdir_p("replay-evidence")
$stdout.sync = true

revisions.each_with_index do |sha, step|
  title = "Docker - docker/#{project} (rolling) step #{step}"
  existing = listed.select { |entry| entry["display_title"] == title }
  abort "Multiple dispatches exist for #{title}" if existing.size > 1
  if existing.empty?
    ref = api("repos/#{repo}/git/ref/heads/#{branch}")
    abort "Replay ref moved from #{harness}" unless ref.dig("object", "sha") == harness
    response = api("#{workflow}/dispatches", "--method", "POST", "-H", "X-GitHub-Api-Version: 2026-03-10",
      input: { ref: branch, inputs: { tool: "Docker", project: "docker/#{project}", mode: "rolling", step: step.to_s } })
    id = response.fetch("workflow_run_id")
  else
    id = existing.first.fetch("id")
  end
  puts "#{title} · https://github.com/#{repo}/actions/runs/#{id}"
  details = nil
  loop do
    details = api("repos/#{repo}/actions/runs/#{id}", retries: 12)
    abort "Unexpected workflow ref for #{id}" unless details["head_sha"] == harness
    break if details["status"] == "completed"
    sleep 45
  end

  destination = "replay-evidence/#{step}-#{id}"
  FileUtils.mkdir_p(destination)
  File.write("#{destination}/run.json", JSON.pretty_generate(details.slice("run_attempt", "head_sha", "conclusion", "html_url")) + "\n")
  artifact = "recorded-results-#{details.fetch('run_attempt')}"
  artifacts = api("repos/#{repo}/actions/runs/#{id}/artifacts", retries: 12).fetch("artifacts")
  abort "Run #{id} produced no collected event records" unless artifacts.any? { |entry| entry["name"] == artifact }
  gh("run", "download", id.to_s, "--repo", repo, "--name", artifact, "--dir", "#{destination}/results")
  records = Dir.glob("#{destination}/results/**/*.json").map { |file| JSON.parse(File.read(file)) }
  passes = records.select do |row|
    row["sha"] == sha && row["step"] == step && row["exit_status"] == 0 &&
      row["output_ok"] == true && row["job_conclusion"] == "success"
  end
  abort "Step #{step} has #{passes.size} verified lanes" unless details["conclusion"] == "success" && passes.size == 2
  gh("run", "download", id.to_s, "--repo", repo, "--name", "activepieces-index-#{details.fetch('run_attempt')}", "--dir", "#{destination}/index")
end
