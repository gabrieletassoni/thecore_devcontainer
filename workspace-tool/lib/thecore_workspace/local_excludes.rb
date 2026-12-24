# frozen_string_literal: true

require "fileutils"

module ThecoreWorkspace
  # Files the tool puts inside an app or ATOM are kept out of its git by the
  # repo's own info/exclude, shared by its worktrees: its .gitignore is the
  # repo's to change.
  module LocalExcludes
    BUNDLE_PATH = "vendor/bundle"
    BUNDLER = ["/.bundle/", "/#{BUNDLE_PATH}/"].freeze

    module_function

    def add(dir, entries)
      exclude = Git.run!(dir, "rev-parse", "--path-format=absolute", "--git-path", "info/exclude").strip
      FileUtils.mkdir_p(File.dirname(exclude))
      listed = File.file?(exclude) ? File.readlines(exclude, chomp: true) : []
      File.open(exclude, "a") { |f| (entries - listed).each { |l| f.puts l } }
    end
  end
end
