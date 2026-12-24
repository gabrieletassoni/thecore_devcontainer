# frozen_string_literal: true

require_relative "../workspace"
require_relative "../atom"
require_relative "../linked_app"

module ThecoreWorkspace
  module Commands
    # `link <atom>... [--app <app>]...`: apps run on the ATOMs' local checkouts.
    class Link < Command
      describe name: "link", group: :atoms, order: 10,
               usage: "link <atom>... [--app <app>]...",
               intent: "Make apps run on the Workspace's local checkout of one or more ATOMs instead of the " \
                       "published gems, without touching their Gemfile.",
               use_when: "to try an unreleased ATOM change in the apps that use it, before its version bump.",
               flows: "/tdd and /implement on an ATOM run it before they try the change in the apps, " \
                      "and unlink when they are done.",
               details: "<atom> is a folder under atoms/ or the gem's name. Without --app it links every app " \
                        "under apps/ that uses the ATOM, directly or through another gem. Only the ATOMs you " \
                        "name are linked, never their dependencies; naming more adds to what is already " \
                        "linked. The app gets a Gemfile.workspace, its lock and Bundler's local gemfile " \
                        "setting, all ignored by git: the real Gemfile and Gemfile.lock never change. While " \
                        "linked, every bundle and rails command warns naming the ATOMs, the prompt shows " \
                        "`linked`, and status lists them. The checkout's version must satisfy the app's " \
                        "requirement: if bundle install fails, that app is left as it was. After a change to " \
                        "the app's Gemfile or Gemfile.lock, link again to take it over."

      def options(opts)
        opts.on("--app APP", "Link only in this app: under apps/, or worktrees/<folder> (repeatable)") do |app|
          (@apps ||= []) << app
        end
      end

      def run(args)
        usage! if args.empty?
        root = Workspace.root
        atoms = args.map { |name| Atom.find!(root, name) }
        plan = @apps ? named_apps(root, atoms) : apps_using(root, atoms)
        LinkedApp.each_app(plan) { |app, chosen| link(app, chosen) }
      end

      private

      # Both plans are app => the ATOMs to link in it. An app named with --app
      # gets them all, also one it does not use yet.
      def named_apps(root, atoms)
        LinkedApp.chosen(root, @apps).to_h { |app| [app, atoms] }
      end

      def apps_using(root, atoms)
        apps = LinkedApp.all(root).reject(&:worktree?)
        plan = apps.to_h { |app| [app, atoms.select { |atom| app.uses?(atom.gem_name) }] }
        unused = atoms - plan.values.flatten
        return plan.reject { |_app, used| used.empty? } if unused.empty?

        raise Error, "no app uses #{unused.map(&:gem_name).join(', ')}: name the apps to link it in with --app"
      end

      def link(app, atoms)
        say "#{app.path}: linking #{atoms.map(&:gem_name).join(', ')} (bundle install)..."
        $stdout.flush
        app.write(app.links.merge(atoms.to_h { |atom| [atom.gem_name, "../../#{atom.path}"] }))
        say "#{app.path}: linked to #{app.links.keys.join(', ')}"
      end
    end
  end
end
