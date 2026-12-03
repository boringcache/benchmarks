require File.join(ENV.fetch("BENCH_ROOT"), "tools/docker/shared/image-publication")

image = DockerImagePublication.image_reference
container, status = Open3.capture2("docker", "run", "--detach", image, "playground")
raise "Could not start RisingWave playground" unless status.success?

id = container.strip
begin
  sleep 10
  state, status = Open3.capture2("docker", "inspect", "--format", "{{.State.Status}}", id)
  unless status.success? && state.strip == "running"
    system("docker", "logs", id)
    raise "RisingWave playground did not stay running"
  end
ensure
  system("docker", "rm", "--force", id)
end
