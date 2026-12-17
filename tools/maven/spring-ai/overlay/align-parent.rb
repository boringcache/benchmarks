parent = "spring-ai-parent</artifactId>"
version = "2.1.1-INTERNAL-SNAPSHOT"
exit unless File.read("upstream/pom.xml").match?(/#{parent}\s*<version>#{Regexp.escape(version)}<\/version>/)

%w[models/spring-ai-google-genai-decision starters/spring-ai-starter-model-google-genai-decision].each do |dir|
  path = "upstream/#{dir}/pom.xml"
  next unless File.file?(path)

  pom = File.read(path)
  File.write(path, pom) if pom.sub!(/#{parent}\s*<version>\K2\.1\.1-SNAPSHOT(?=<\/version>)/, version)
end
