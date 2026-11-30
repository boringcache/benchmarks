require "digest"

Dir.chdir("upstream/web/.next") do
  raise "Next.js server or client artifacts are missing" unless File.size?("server/app-paths-manifest.json") && File.size?("build-manifest.json")

  files = Dir.glob("{server,static}/**/*").select { |path| File.file?(path) }.sort
  raise "Next.js build output is empty" if files.empty?

  digest = Digest::SHA256.new
  files.each { |path| digest.update("#{path}\0#{Digest::SHA256.file(path).hexdigest}\n") }
  puts "Next.js output: #{files.size} files, sha256 #{digest.hexdigest}"
end
