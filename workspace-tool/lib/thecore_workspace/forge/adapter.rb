# frozen_string_literal: true

require "json"

module ThecoreWorkspace
  module Forge
    # One forge's adapter: creates a repo for a local one and sets it up per the
    # working rules. The forge's CLI (gh, glab) does every call through its
    # `api` command, so its login is the only credential the tool uses:
    #
    #   adapter = Forge.adapter(target)
    #   adapter.check!(public: false)        # before writing anything: logged in, owner exists,
    #                                        # its plan can protect such a repo
    #   url = adapter.publish(dir, name, branch: "release/3", public: false,
    #                         checks: adapter.required_checks(dir), direct_push: false)
    #
    # publish creates the repo `name` under the target's owner, adds it as
    # `origin` of the git repo in dir and pushes `branch` there (tracking it),
    # makes `branch` the default, protects it (changes through pull or merge
    # requests only, no approvals, no force push, no deletion; with checks, the
    # named CI checks must be green: GitHub requires those names, GitLab a
    # successful pipeline; with direct_push, Maintainers may also push directly,
    # for the umbrella), protects the stable tags and, where the forge has them,
    # turns on secret scanning and push protection. It returns the repo's page.
    class Adapter
      attr_reader :target

      def initialize(target)
        @target = target
      end

      # Raises when a repo like this could not be created and set up there.
      def check!(public: false)
        check_cli!
        check_owner!(public: public)
      end

      def publish(dir, name, branch:, public: false, checks: [], direct_push: false)
        repo = create(name, public: public)
        push(dir, repo.fetch(:clone_url), branch)
        make_default(branch)
        protect_branch(branch, checks: checks, direct_push: direct_push)
        protect_stable_tags
        enable_secret_scanning(public: public)
        repo.fetch(:web_url)
      end

      def enable_secret_scanning(public:); end

      private

      # The bare dev image, where the first `new` runs, has no forge CLI.
      def check_cli!
        return if ENV.fetch("PATH", "").split(File::PATH_SEPARATOR).any? { |d| File.executable?(File.join(d, cli)) }

        raise Error, "#{cli} is not installed here, and #{target} needs it. It comes with a Workspace's " \
                     "devcontainer, not with the dev image alone: run this command inside an open Workspace (for the " \
                     "first one, `new` without --forge, open it, then create its repo from its terminal: the guide's " \
                     "start/first-workspace.md)"
      end

      # The forge CLI's `api` call: method, endpoint relative to the API root,
      # an optional JSON body. Returns the parsed response ({} for none), or
      # raises Error naming the call; with allow_failure, nil instead.
      def api(method, endpoint, body = nil, allow_failure: false)
        cmd = [cli, "api", "--hostname", target.host, "--method", method]
        cmd += ["--header", "Content-Type: application/json", "--input", "-"] if body
        out = Shell.run!(*cmd, endpoint, stdin_data: body ? JSON.generate(body) : "")
        out.strip.empty? ? {} : JSON.parse(out)
      rescue Error => e
        return nil if allow_failure

        raise Error, "#{target.kind} (#{target.host}): #{method} #{endpoint}: #{e.message}"
      end

      # Pushes with the forge CLI as git's credential helper for the forge's
      # host, whatever git's own configuration says (no effect on non-https URLs).
      def push(dir, url, branch)
        Git.run!(dir, "remote", "add", "origin", url)
        key = "credential.https://#{target.host}.helper"
        env = { "GIT_CONFIG_COUNT" => "2",
                "GIT_CONFIG_KEY_0" => key, "GIT_CONFIG_VALUE_0" => "",
                "GIT_CONFIG_KEY_1" => key, "GIT_CONFIG_VALUE_1" => "!#{cli} auth git-credential" }
        Git.run!(dir, "push", "-q", "-u", "origin", "#{branch}:refs/heads/#{branch}", env: env)
      end
    end
  end
end
