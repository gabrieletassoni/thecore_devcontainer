# frozen_string_literal: true

require_relative "../workspace"
require_relative "../submodule"

module ThecoreWorkspace
  module Commands
    # `status`: one line per submodule of the umbrella, with what keeps it from
    # being at its tracked branch's tip.
    class Status < Command
      describe name: "status", group: :everyday, order: 20,
               usage: "status [--offline]",
               intent: "Show every app, ATOM and companion of the Workspace and whether it is behind, dirty, " \
                       "off its tracked branch or has unpushed commits.",
               use_when: "to see the Workspace's state at once: before sync, before starting work, " \
                         "and when something behaves as if it were on other code.",
               flows: "none: a person runs it; agents may run it to see the state before touching a submodule.",
               details: "It fetches each submodule first (--offline: compare with what was last fetched). " \
                        "States: up to date; behind N (origin's tracked branch has N commits more: sync moves " \
                        "it); unpushed N (local commits not on origin); dirty (local changes, untracked files " \
                        "included); off-branch (on another branch) or detached; not recorded (checked out at " \
                        "another commit than the umbrella records: sync records it); not initialised."

      def options(opts)
        opts.on("--offline", "Do not fetch: compare with each submodule's last fetch") { @offline = true }
      end

      def run(args)
        usage! unless args.empty?
        root = Workspace.root
        submodules = Submodule.all(root)
        return say("No apps, ATOMs or companions in this Workspace yet.") if submodules.empty?

        width = submodules.map { |s| s.path.length }.max
        submodules.each { |s| say "#{s.path.ljust(width)}  #{(s.tracked_branch || '?').ljust(10)}  #{state_of(s)}" }
      end

      private

      def state_of(submodule)
        return "not initialised" unless submodule.initialised?

        submodule.fetch? unless @offline
        submodule.state.flags.then { |f| f.empty? ? "up to date" : f.join(", ") }
      end
    end
  end
end
