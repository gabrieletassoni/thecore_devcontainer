# frozen_string_literal: true

require "digest"
require "json"

module ThecoreWorkspace
  # The Workspace's version stamp (spec #76): which thecore_devcontainer version
  # generated .devcontainer/, CLAUDE.md and docs/guide/, and the sha256 of every
  # file it generated, so `update` can refuse when one was edited by hand.
  # Read and written only by thecore-workspace; committed in the umbrella.
  module Stamp
    FILE = ".thecore-workspace-stamp.json"

    module_function

    def path(root)
      File.join(root, FILE)
    end

    # files: the generated paths, relative to root (the renderer's manifest).
    def write(root, version:, name:, major:, files:)
      data = {
        "thecore_devcontainer" => version,
        "name" => name,
        "major" => major,
        "files" => files.sort.to_h { |f| [f, checksum(File.join(root, f))] }
      }
      File.write(path(root), "#{JSON.pretty_generate(data)}\n")
      data
    end

    def read(root)
      JSON.parse(File.read(path(root)))
    rescue Errno::ENOENT
      raise Error, "#{root} has no version stamp (#{FILE}): it was not made by thecore-workspace"
    end

    # The stamped files that were edited, or removed, since the stamp was written.
    def edited_files(root)
      read(root).fetch("files").reject do |f, sum|
        file = File.join(root, f)
        File.file?(file) && checksum(file) == sum
      end.keys
    end

    def checksum(file)
      Digest::SHA256.file(file).hexdigest
    end
  end
end
