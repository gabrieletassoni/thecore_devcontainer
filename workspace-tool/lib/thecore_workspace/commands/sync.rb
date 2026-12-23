# frozen_string_literal: true

require "open3"
require_relative "../workspace"
require_relative "../submodule"

module ThecoreWorkspace
  module Commands
    # `sync`: every clean, initialised submodule fast-forwarded to its tracked
    # branch's tip, the pointers recorded in one umbrella commit, pushed.
    class Sync < Command
      MESSAGE = "chore(workspace): sync submodule pointers"

      describe name: "sync", group: :current, order: 10,
               usage: "sync",
               intent: "Fast-forward every app, ATOM and companion to its tracked branch's tip and record " \
                       "the pointers in one umbrella commit, pushed.",
               use_when: "after merges in the Workspace's repos, to bring the checkouts and the umbrella's " \
                         "pointers up to date; it never touches a submodule with work in progress.",
               flows: "none: a person runs it; no skill flow moves the umbrella's pointers.",
               details: "For each initialised submodule: fetch, then fast-forward its tracked branch " \
                        "(release/<N>, a companion's default branch) to origin's tip; a detached checkout " \
                        "already on origin's branch is put on that branch. A submodule with local changes, " \
                        "unpushed commits or on another branch is skipped and named, and sync still exits 0. " \
                        "The moved pointers go in one commit '#{MESSAGE}', pushed to the umbrella's " \
                        "remote (none: it says so)."

      def run(args)
        usage! unless args.empty?
        root = Workspace.root
        identity = Git.identity_env
        moved = []
        skipped = []
        Submodule.all(root).select(&:initialised?).each do |s|
          reason = move(s)
          reason ? skipped << "#{s.path}: #{reason}" : (moved << s.path if s.state.moved?)
        end
        record(root, moved, identity)
        say "Skipped (left as they are, pointers not moved):\n  #{skipped.join("\n  ")}" unless skipped.empty?
      end

      private

      # Moves the submodule to its tracked tip; returns why it was skipped, or nil.
      def move(submodule)
        return "fetch failed" unless submodule.fetch?

        state = submodule.state
        reason = skip_reason(submodule, state)
        return reason if reason

        done = if state.detached?
                 submodule.git("checkout", "-q", "-B", state.branch, state.remote)
               else
                 submodule.git("merge", "-q", "--ff-only", state.remote)
               end
        done ? nil : "cannot fast-forward #{state.branch}"
      end

      def skip_reason(submodule, state)
        return "no tracked branch found" unless state.branch
        return "local changes" if state.dirty
        return "on branch #{state.head_branch}, it tracks #{state.branch}" if state.off_branch?

        unpushed_reason(submodule, state)
      end

      def unpushed_reason(submodule, state)
        return "origin has no branch #{state.branch}" unless state.remote
        return "#{state.ahead} unpushed commit(s)" if state.ahead.positive?
        return unless state.detached? && local_branch_ahead?(submodule, state)

        "its local #{state.branch} has unpushed commits"
      end

      def local_branch_ahead?(submodule, state)
        local = submodule.git("rev-parse", "-q", "--verify", "refs/heads/#{state.branch}")
        local && submodule.git("rev-list", "--count", "#{state.remote}..#{local}").to_i.positive?
      end

      def record(root, moved, identity)
        return say("Every submodule is at its recorded pointer: nothing to commit.") if moved.empty?

        Git.run!(root, "commit", "-q", "-m", MESSAGE, "--", *moved, env: identity)
        say "Moved and recorded:\n  #{moved.join("\n  ")}"
        push(root)
      end

      def push(root)
        branch = Git.run!(root, "symbolic-ref", "--short", "HEAD").strip
        remotes = Git.run!(root, "remote").split
        remote = remotes.include?("origin") ? "origin" : remotes.first
        upstream, _err, status = Open3.capture3("git", "-C", root, "config", "--get", "branch.#{branch}.remote")
        remote = upstream.strip if status.success? && !upstream.strip.empty?
        return say("The umbrella has no remote: the commit was not pushed.") unless remote

        Git.run!(root, "push", "-q", remote, "HEAD:refs/heads/#{branch}")
        say "Pushed #{branch} to #{remote}."
      end
    end
  end
end
