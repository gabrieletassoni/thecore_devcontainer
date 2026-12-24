# frozen_string_literal: true

require "digest"
require "json"

module ThecoreWorkspace
  # The Workspace's version stamp (spec #76): which thecore_devcontainer version
  # generated .devcontainer/, CLAUDE.md and docs/guide/, and the sha256 of every
  # file it generated and of .gitignore's managed block, so `update` can refuse
  # when one was edited by hand.
  # Read and written only by thecore-workspace; committed in the umbrella.
  module Stamp
    FILE = ".thecore-workspace-stamp.json"

    # The folders the renderer replaces whole (its MANAGED_DIRS).
    MANAGED_DIRS = [".devcontainer", "docs/guide"].freeze
    GITIGNORE = ".gitignore"
    BLOCK = /^\# BEGIN thecore-workspace.*?^\# END thecore-workspace[^\n]*/m
    BLOCK_NAME = "#{GITIGNORE} (its thecore-workspace block)".freeze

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
        "files" => files.sort.to_h { |f| [f, checksum(File.join(root, f))] },
        "gitignore_block" => block_checksum(root)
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
      stamp = read(root)
      edited = stamp.fetch("files").reject do |f, sum|
        file = File.join(root, f)
        File.file?(file) && checksum(file) == sum
      end.keys
      edited << BLOCK_NAME if stamp.key?("gitignore_block") && stamp["gitignore_block"] != block_checksum(root)
      edited
    end

    # The files in the managed folders that the tool did not generate, those git
    # ignores (.devcontainer/.env) apart.
    def added_files(root)
      listed = Git.run!(root, "ls-files", "-z", "--cached", "--others", "--exclude-standard", "--", *MANAGED_DIRS)
      (listed.split("\0").uniq - read(root).fetch("files").keys).select do |f|
        file = File.join(root, f)
        File.exist?(file) || File.symlink?(file)
      end
    end

    def block_checksum(root)
      file = File.join(root, GITIGNORE)
      block = File.file?(file) && File.read(file)[BLOCK]
      Digest::SHA256.hexdigest(block) if block
    end

    def checksum(file)
      Digest::SHA256.file(file).hexdigest
    end
  end
end
