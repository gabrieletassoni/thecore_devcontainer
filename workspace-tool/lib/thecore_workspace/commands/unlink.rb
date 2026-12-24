# frozen_string_literal: true

require_relative "../workspace"
require_relative "../linked_app"

module ThecoreWorkspace
  module Commands
    # `unlink <atom>... [--app <app>]...`: apps go back to the published gems.
    class Unlink < Command
      describe name: "unlink", group: :atoms, order: 20,
               usage: "unlink <atom>... [--app <app>]...",
               intent: "Put linked apps back on the published gems of one or more ATOMs.",
               use_when: "when you have finished trying a local ATOM change in the apps, and before you " \
                         "release the ATOM or an app.",
               flows: "/tdd and /implement on an ATOM run it when they are done with the linked apps.",
               details: "<atom> is a folder under atoms/ or the gem's name. Without --app it unlinks the " \
                        "ATOM from every app and worktree linked to it. With the last ATOM the app's " \
                        "Gemfile.workspace, its lock and Bundler's local gemfile setting are removed: the " \
                        "app is on its real Gemfile and Gemfile.lock again, which never changed."

      def options(opts)
        opts.on("--app APP", "Unlink only in this app: under apps/, or worktrees/<folder> (repeatable)") do |app|
          (@apps ||= []) << app
        end
      end

      def run(args)
        usage! if args.empty?
        plan = LinkedApp.chosen(Workspace.root, @apps || [], &:linked?).to_h do |app|
          [app, args.flat_map { |name| linked_gems(app, name) }.uniq]
        end
        plan.reject! { |_app, gems| gems.empty? }
        return say("Not linked to #{args.join(', ')}: nothing to unlink.") if plan.empty?

        LinkedApp.each_app(plan) { |app, gems| unlink(app, gems) }
      end

      private

      # The app's linked gems the name means: a gem, or a folder of atoms/ (which
      # may no longer be there).
      def linked_gems(app, name)
        name = name.delete_prefix("atoms/").chomp("/")
        app.links.select { |gem, target| gem == name || File.basename(target) == name }.keys
      end

      def unlink(app, gems)
        rest = app.links.except(*gems)
        return unlink_all(app, gems) if rest.empty?

        app.write(rest)
        say "#{app.path}: unlinked #{gems.join(', ')}, still linked to #{rest.keys.join(', ')}"
      end

      def unlink_all(app, gems)
        installed = app.clear
        say "#{app.path}: unlinked #{gems.join(', ')}, back on its Gemfile.lock"
        say "#{app.path}: its own bundle is not installed: run bundle install there" unless installed.zero?
      end
    end
  end
end
