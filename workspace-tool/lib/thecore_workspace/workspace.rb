# frozen_string_literal: true

module ThecoreWorkspace
  # The Workspace a command runs in: the nearest folder, from the current one
  # up, holding WORKSPACE.md (the same rule as thecore-workspace-db.sh, spec #75).
  module Workspace
    MARKER = "WORKSPACE.md"

    module_function

    def root(from = Dir.pwd)
      dir = File.expand_path(from)
      loop do
        return dir if File.file?(File.join(dir, MARKER))

        parent = File.dirname(dir)
        if parent == dir
          raise Error, "#{File.expand_path(from)} is not inside a Workspace (no #{MARKER} in it or above it)"
        end

        dir = parent
      end
    end

    # The Workspace's Thecore major, from its version stamp (the tool's own when
    # the stamp is missing).
    def major(root)
      Stamp.read(root).fetch("major").to_i
    rescue Error, KeyError
      Environment.major
    end
  end
end
