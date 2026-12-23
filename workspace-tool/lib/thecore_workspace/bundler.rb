# frozen_string_literal: true

module ThecoreWorkspace
  # Bundler and Rails as the tool runs them in an app or ATOM: with the folder's
  # own .bundle/config, whatever the terminal's environment says.
  module Bundler
    CLEAN = { "BUNDLE_APP_CONFIG" => nil, "BUNDLE_GEMFILE" => nil, "DATABASE_URL" => nil }.freeze

    module_function

    def config!(dir, *)
      Shell.run!("bundle", "config", *, env: CLEAN, chdir: dir)
    end

    # Runs cmd in dir on the terminal, returns its exit code. frozen: the lock
    # must already match the Gemfile, and is never written.
    def run(dir, *cmd, frozen: false, env: {})
      env = CLEAN.merge("BUNDLE_FROZEN" => frozen.to_s, "BUNDLE_DEPLOYMENT" => "false").merge(env)
      Shell.pass_through(*cmd, env: env, chdir: dir)
    end
  end
end
