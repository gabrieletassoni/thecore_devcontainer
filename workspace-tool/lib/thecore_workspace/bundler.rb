# frozen_string_literal: true

require_relative "local_excludes"

module ThecoreWorkspace
  # Bundler and Rails as the tool runs them in an app or ATOM: with the folder's
  # own .bundle/config, whatever the terminal's environment says.
  module Bundler
    CLEAN = { "BUNDLE_APP_CONFIG" => nil, "BUNDLE_GEMFILE" => nil, "DATABASE_URL" => nil }.freeze

    module_function

    def config!(dir, *)
      Shell.run!("bundle", "config", *, env: CLEAN, chdir: dir)
    end

    # The local Bundler config of an app or ATOM: its gems in its own
    # vendor/bundle, which git does not see. A path already set is kept. Returns
    # whether it set one.
    def local_path!(dir)
      return false unless File.file?(File.join(dir, "Gemfile"))

      LocalExcludes.add(dir, LocalExcludes::BUNDLER)
      config = File.join(dir, ".bundle/config")
      return false if File.file?(config) && File.read(config).match?(/^BUNDLE_PATH:/)

      config!(dir, "set", "--local", "path", LocalExcludes::BUNDLE_PATH)
      true
    end

    # Runs cmd in dir on the terminal, returns its exit code. frozen: the lock
    # must already match the Gemfile, and is never written.
    def run(dir, *cmd, frozen: false, env: {})
      env = CLEAN.merge("BUNDLE_FROZEN" => frozen.to_s, "BUNDLE_DEPLOYMENT" => "false").merge(env)
      Shell.pass_through(*cmd, env: env, chdir: dir)
    end
  end
end
