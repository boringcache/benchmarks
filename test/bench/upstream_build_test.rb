require_relative "test_helper"

class UpstreamBuildTest < Minitest::Test
  def test_spring_parent_alignment_is_limited_to_the_two_broken_modules
    Dir.mktmpdir do |dir|
      root = File.join(dir, "upstream")
      paths = %w[models/spring-ai-google-genai-decision starters/spring-ai-starter-model-google-genai-decision models/other].map do |name|
        path = File.join(root, name, "pom.xml")
        FileUtils.mkdir_p(File.dirname(path))
        path
      end
      broken = "<artifactId>spring-ai-parent</artifactId>\n<version>2.1.1-SNAPSHOT</version>"
      aligned = broken.sub("SNAPSHOT", "INTERNAL-SNAPSHOT")
      paths.each { File.write(it, broken) }
      parent = File.join(root, "pom.xml")
      script = File.join(Bench::ROOT, "tools/maven/spring-ai/overlay/align-parent.rb")
      File.write(parent, broken)
      assert system(RbConfig.ruby, script, chdir: dir)
      assert_equal [broken] * 3, paths.map { File.read(it) }
      File.write(parent, aligned)
      assert system(RbConfig.ruby, script, chdir: dir)
      assert_equal [aligned, aligned, broken], paths.map { File.read(it) }
    end
  end

  def test_moon_keeps_the_original_workspace_and_accepts_only_a_real_console_build
    kase = Bench::Catalog.new.find_case("moon/zitadel")
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "upstream/.moon"))
      FileUtils.mkdir_p(File.join(dir, ".bin"))
      assert system("bash", File.join(kase.overlay_dir, "prepare.sh"), chdir: dir)
      base = ENV.to_h.merge("BENCH_DIR" => dir)
      env = base.merge(kase.env(base))
      launcher = File.join(dir, ".bin/moon")
      assert File.executable?(launcher)
      refute File.symlink?(launcher)
      bin = File.join(dir, "upstream/node_modules/.bin")
      FileUtils.mkdir_p(bin)
      FileUtils.ln_s(RbConfig.ruby, File.join(bin, "moon"))
      output = IO.popen(env, ["bash", "-c", 'moon -e "puts ARGV" console:build "two words"'], chdir: File.join(dir, "upstream"), &:read)
      assert_equal ["console:build", "two words"], output.lines(chomp: true)
      refute system("bash", "-c", kase.check, chdir: dir)
      %w[internal apps/api/internal].each do |base|
        output = File.join(dir, "upstream", base, "staticui/console/dist/index.html")
        FileUtils.mkdir_p(File.dirname(output))
        File.write(output, "console")
        assert system("bash", "-c", kase.check, chdir: dir)
        File.unlink(output)
      end
    end
  end
end
