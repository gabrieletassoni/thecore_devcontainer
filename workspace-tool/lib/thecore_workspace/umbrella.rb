# frozen_string_literal: true

require "open3"

module ThecoreWorkspace
  # The umbrella repo against its remote: the current branch and the same branch
  # of the remote it follows (its upstream's, else origin, else the first one).
  class Umbrella
    attr_reader :root, :branch, :remote

    def initialize(root)
      @root = root
      @branch = capture("symbolic-ref", "-q", "--short", "HEAD") or
        raise Error, "the umbrella is on no branch (detached HEAD): git switch to its release branch first"
      remotes = Git.run!(root, "remote").split
      @remote = capture("config", "--get", "branch.#{@branch}.remote") ||
                (remotes.include?("origin") ? "origin" : remotes.first)
    end

    # Fetches the remote and takes its new commits, returns whether there were
    # any. Raises, with nothing changed, when it cannot: both sides have commits
    # of their own, or local changes are in the way.
    def fast_forward!
      return false unless remote

      Git.run!(root, "fetch", "-q", remote)
      return false unless tip && behind.positive?

      if ahead.positive?
        raise Error, "the umbrella and its remote have diverged: #{branch} has #{ahead} commit(s) #{remote} " \
                     "lacks, and #{remote} #{behind} it lacks. Nothing was changed: run `git pull --rebase` in " \
                     "the umbrella, then sync again"
      end
      Git.run!(root, "merge", "-q", "--ff-only", tip)
      true
    end

    def unpushed?
      tip.nil? || ahead.positive?
    end

    def push!
      Git.run!(root, "push", "-q", remote, "HEAD:refs/heads/#{branch}")
    end

    private

    # The remote's branch as last fetched, nil when it has none yet.
    def tip
      capture("rev-parse", "-q", "--verify", "refs/remotes/#{remote}/#{branch}^{commit}")
    end

    def ahead = count("#{tip}..HEAD")
    def behind = count("HEAD..#{tip}")

    def count(range)
      Git.run!(root, "rev-list", "--count", range).to_i
    end

    def capture(*)
      out, _err, status = Open3.capture3("git", "-C", root, *)
      status.success? && !out.strip.empty? ? out.strip : nil
    end
  end
end
