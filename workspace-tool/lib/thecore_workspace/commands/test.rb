# frozen_string_literal: true

require_relative "../workspace"
require_relative "../atom"
require_relative "../linked_app"
require_relative "../suite"

module ThecoreWorkspace
  module Commands
    # `test <atom>` and `test --all`: several suites, one summary.
    class Test < Command
      describe name: "test", group: :atoms, order: 30,
               usage: "test <atom> | test --all",
               intent: "Run an ATOM's suite and those of the apps linked to it, or with --all every app's and " \
                       "ATOM's, and fail if any fails.",
               use_when: "after link, to know that an ATOM change works everywhere before you release it; " \
                         "--all after a Workspace-wide change, such as a Rails upgrade.",
               flows: "/tdd and /implement on an ATOM run test <atom> before the version bump.",
               details: "<atom> is a folder under atoms/ or the gem's name; its apps are those link linked to " \
                        "it, worktrees included. Each suite runs as in the ATOM CI line, on its folder's _test " \
                        "database: bundle install, then db:create in the dummy app and rake test for an ATOM, " \
                        "db:prepare and rails test for an app. All suites run even when one fails; the " \
                        "summary has one line for each. The coverage floor is checked only by CI. With --all " \
                        "a repo that is not checked out is named as not run and counted in the last line; the " \
                        "exit code is only about the suites that ran."

      def options(opts)
        opts.on("--all", "Run every app's and every ATOM's suite") { @all = true }
      end

      def run(args)
        usage! unless args.size == (@all ? 0 : 1)
        root = Workspace.root
        suites = @all ? every_suite(root) : atom_suites(root, args.first)
        return say("No apps or ATOMs in this Workspace yet.") if suites.empty?

        suites.each { |suite| run_suite(suite) }
        summary(suites)
      end

      private

      def every_suite(root)
        linked = LinkedApp.all(root).select(&:linked?).map(&:path)
        %w[atoms apps].flat_map { |folder| Dir.glob("#{folder}/*/", base: root).sort }.map do |dir|
          path = dir.chomp("/")
          Suite.new(root, path, linked: linked.include?(path))
        end
      end

      def atom_suites(root, name)
        atom = Atom.find!(root, name)
        apps = LinkedApp.all(root).select { |app| app.linked?(atom.gem_name) }
        say "No app is linked to #{atom.gem_name}: only its own suite runs (thecore-workspace link)." if apps.empty?
        [Suite.new(root, atom.path), *apps.map { |app| Suite.new(root, app.path, linked: true) }]
      end

      def run_suite(suite)
        say "\n=== #{suite.path} ==="
        $stdout.flush
        suite.run
      end

      def summary(suites)
        width = suites.map { |s| s.path.length }.max
        say "\n=== Summary ==="
        suites.each { |s| say "#{s.path.ljust(width)}  #{s.result}" }
        say_not_run(suites.count(&:not_run?), suites.size)
        $stdout.flush
        failed = suites.select(&:failed?)
        raise Error, "failed: #{failed.map(&:path).join(', ')}" unless failed.empty?
      end

      def say_not_run(count, total)
        return if count.zero?

        say "#{count} of #{total} not run (git submodule update --init <path> checks one out)."
      end
    end
  end
end
