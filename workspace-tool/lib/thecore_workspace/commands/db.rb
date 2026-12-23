# frozen_string_literal: true

module ThecoreWorkspace
  module Commands
    # `db ...`: spec #75's DB script, thecore-workspace-db.sh, with the same
    # arguments, output and exit code.
    class Db < Command
      describe name: "db", group: :everyday, order: 10,
               usage: "db create|drop|reset|prune [folder]",
               intent: "Create, drop or reset the _dev and _test databases of an app, an ATOM or a worktree, " \
                       "or prune those whose folder is gone.",
               use_when: "after adding an app or ATOM or creating a ticket's worktree (create), to start " \
                         "from empty databases (reset), and after removing worktrees (prune).",
               flows: "/implement and /tdd run db create in a new ticket worktree before its first tests, " \
                      "and db prune after removing it.",
               details: "[folder] defaults to the current one and may be any folder inside an app (apps/), " \
                        "an ATOM (atoms/) or a worktree (worktrees/); its databases are named after that " \
                        "folder, '-' turned into '_'. prune works on the whole Workspace."
      pass_through_arguments!

      def run(args)
        status = Shell.pass_through(Environment.script("thecore-workspace-db.sh"), *args)
        raise Error.new(nil, status: status) unless status.zero?
      end
    end
  end
end
