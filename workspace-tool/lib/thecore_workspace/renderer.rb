# frozen_string_literal: true

require "tmpdir"

module ThecoreWorkspace
  # Spec #75's renderer, thecore-workspace-render.sh.
  module Renderer
    NAME = /\A[a-z0-9][a-z0-9_-]*\z/

    module_function

    # The renderer's rule for a Workspace name (it names the compose project).
    def check_name!(name)
      return if NAME.match?(name)

      raise UsageError, "workspace name '#{name}' must be lowercase letters, digits, '-' and '_', " \
                        "starting with a letter or digit (it names the compose project)"
    end

    # Renders the Workspace template into target; returns the generated files,
    # relative to target, as the renderer lists them in its manifest. The
    # renderer fills CLAUDE.md's command section by calling this tool back.
    def render(target, name, major)
      Dir.mktmpdir("thecore-workspace") do |tmp|
        manifest = File.join(tmp, "manifest")
        env = { "THECORE_WORKSPACE_MANIFEST" => manifest, "THECORE_WORKSPACE_TOOL" => Environment.executable }
        Shell.run!(Environment.script("thecore-workspace-render.sh"), target, name, major.to_s, env: env)
        File.readlines(manifest, chomp: true).reject(&:empty?)
      end
    end
  end
end
