project_path = ENV.delete("BUNDLE_PATH")
require "bundler/setup"
ENV["BUNDLE_PATH"] = project_path if project_path
