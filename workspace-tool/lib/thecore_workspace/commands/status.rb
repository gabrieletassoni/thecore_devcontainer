# frozen_string_literal: true

require_relative "../workspace"
require_relative "../submodule"
require_relative "../linked_app"

module ThecoreWorkspace
  module Commands
    # `status`: one line per submodule of the umbrella, with what keeps it from
    # being at its tracked branch's tip and, for an app, the ATOMs linked to it.
    class Status < Command
      describe name: "status", group: :everyday, order: 20,
               usage: "status [--offline]",
               intent: "Show every app, ATOM and companion of the Workspace and whether it is behind, dirty, " \
                       "off its tracked branch, has unpushed commits or is linked to local ATOMs.",
               use_when: "to see the Workspace's state at once: before sync, before starting work, " \
                         "and when something behaves as if it were on other code.",
               flows: "none: a person runs it; agents may run it to see the state before touching a submodule.",
               details: "It fetches each submodule first (--offline: compare with what was last fetched); " \
                        "`fetch failed, as last fetched` first in a line says that it could not, so the rest may be " \
                        "old. " \
                        "States: up to date; behind N (origin's tracked branch has N commits more: sync moves " \
                        "it); unpushed N (local commits not on origin); dirty (local changes, untracked files " \
                        "included); off-branch (on another branch) or detached; not recorded (checked out at " \
                        "another commit than the umbrella records: sync records it); not initialised. " \
                        "An app that link put on local ATOMs also shows linked: and their names, a linked " \
                        "worktree its own line; when nothing is linked the last line says so."

      def options(opts)
        opts.on("--offline", "Do not fetch: compare with each submodule's last fetch") { @offline = true }
      end

      def run(args)
        usage! unless args.empty?
        root = Workspace.root
        submodules = Submodule.all(root)
        return say("No apps, ATOMs or companions in this Workspace yet.") if submodules.empty?

        links = links(root)
        worktrees = links.except(*submodules.map(&:path)).map { |path, linked| [path, "-", linked] }
        print_rows(submodules.map { |s| row(s, links[s.path]) } + worktrees)
        say "No app is linked to a local ATOM." if links.empty?
      end

      private

      # Every linked app and worktree: path => "linked: atom_a, atom_b".
      def links(root)
        LinkedApp.all(root).select(&:linked?).to_h { |app| [app.path, "linked: #{app.links.keys.join(', ')}"] }
      end

      def row(submodule, linked)
        [submodule.path, submodule.tracked_branch || "?", [state_of(submodule), linked].compact.join("; ")]
      end

      def print_rows(rows)
        width = rows.map { |path, *| path.length }.max
        rows.each { |path, branch, state| say "#{path.ljust(width)}  #{branch.ljust(10)}  #{state}" }
      end

      def state_of(submodule)
        return "not initialised" unless submodule.initialised?

        stale = !@offline && !submodule.fetch
        flags = submodule.state.flags
        flags = ["up to date"] if flags.empty?
        [*("fetch failed, as last fetched" if stale), *flags].join(", ")
      end
    end
  end
end
