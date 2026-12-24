# frozen_string_literal: true

require_relative "../workspace"
require_relative "../submodule"
require_relative "../bundler"
require_relative "../umbrella"

module ThecoreWorkspace
  module Commands
    # `sync`: the umbrella fast-forwarded to its remote, every clean, initialised
    # submodule to its tracked branch's tip, the pointers recorded in one umbrella
    # commit, and whatever the umbrella has to push, pushed.
    class Sync < Command
      MESSAGE = "chore(workspace): sync submodule pointers"

      describe name: "sync", group: :current, order: 10,
               usage: "sync",
               intent: "Fast-forward every app, ATOM and companion to its tracked branch's tip and record " \
                       "the pointers in one umbrella commit, pushed.",
               use_when: "after merges in the Workspace's repos, to bring the checkouts and the umbrella's " \
                         "pointers up to date; it never touches a submodule with work in progress.",
               flows: "none: a person runs it; no skill flow moves the umbrella's pointers.",
               details: "First the umbrella itself: fetched and fast-forwarded to its remote branch. When both have " \
                        "commits of their own it stops there, before changing anything. " \
                        "For each initialised submodule: fetch, then fast-forward its tracked branch " \
                        "(release/<N>, a companion's default branch) to origin's tip; a detached checkout " \
                        "already on origin's branch is put on that branch. A submodule with local changes, " \
                        "unpushed commits or on another branch is skipped and named, and sync still exits 0. " \
                        "An app or ATOM with no local Bundler path (checked out by hand) gets add-app's, " \
                        "vendor/bundle: run bundle install there again. " \
                        "The moved pointers go in one commit '#{MESSAGE}', pushed to the umbrella's " \
                        "remote with any other commit it still lacks, such as add-app's (no remote: it says so)."

      def run(args)
        usage! unless args.empty?
        root = Workspace.root
        identity = Git.identity_env
        umbrella = Umbrella.new(root)
        updated = umbrella.fast_forward!
        say "Fast-forwarded the umbrella's #{umbrella.branch} to #{umbrella.remote}." if updated
        submodules = Submodule.all(root).select(&:initialised?)
        bundler_paths(submodules)
        moved, skipped = move_all(submodules)
        record(root, moved, identity)
        push(umbrella)
        say "Skipped (left as they are, pointers not moved):\n  #{skipped.join("\n  ")}" unless skipped.empty?
      end

      private

      # [the paths whose pointer moved, "path: why" of the skipped ones]
      def move_all(submodules)
        moved = []
        skipped = []
        submodules.each do |s|
          reason = move(s)
          reason ? skipped << "#{s.path}: #{reason}" : (moved << s.path if s.state.moved?)
        end
        [moved, skipped]
      end

      # add-app's and add-atom's local Bundler path, for the ones git checked out.
      def bundler_paths(submodules)
        set = submodules.select do |s|
          s.path.start_with?("apps/", "atoms/") && !s.git("ls-files", ".bundle/config").to_s.include?("config") &&
            Bundler.local_path!(s.dir)
        end
        return if set.empty?

        say "Gems now go in vendor/bundle (run bundle install there):\n  #{set.map(&:path).join("\n  ")}"
      end

      # Moves the submodule to its tracked tip; returns why it was skipped, or nil.
      def move(submodule)
        return "fetch failed" unless submodule.fetch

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
      end

      def push(umbrella)
        return say("The umbrella has no remote: nothing was pushed.") unless umbrella.remote
        return unless umbrella.unpushed?

        umbrella.push!
        say "Pushed #{umbrella.branch} to #{umbrella.remote}."
      end
    end
  end
end
