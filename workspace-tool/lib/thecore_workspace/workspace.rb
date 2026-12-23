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

    # The http(s) URL a section of root's WORKSPACE.md declares for the tool, in
    # a line of its own `URL: https://...` (a list item or bold key too), or nil.
    def declared_url(root, section)
      file = File.join(root, MARKER)
      return nil unless File.file?(file)

      text = File.read(file)[/^## #{Regexp.escape(section)}[ \t]*\n(.*?)(?=^## |\z)/m, 1].to_s
      url = text[/^[ \t]*(?:[-*][ \t]+)?(?:\*\*)?URL:(?:\*\*)?[ \t]*<?([^\s>]+)>?[ \t]*$/i, 1]
      return url if url.nil? || url.match?(%r{\Ahttps?://}i)

      raise Error, "#{MARKER}'s #{section} URL '#{url}' is not an http(s) URL"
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
