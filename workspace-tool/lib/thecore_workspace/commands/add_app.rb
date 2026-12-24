# frozen_string_literal: true

require_relative "../add_repo"
require_relative "../new_repo"

module ThecoreWorkspace
  module Commands
    # `add-app <url>`: an existing host app joins the Workspace (AddRepo).
    # `add-app --new <name>`: a new one is generated, put on the forge and added
    # (NewRepo).
    class AddApp < AddRepo
      include NewRepo

      FOLDER = "apps"
      KIND = "app"
      RAILS = true

      describe name: "add-app", group: :create, order: 20,
               usage: "add-app <url> | add-app --new <name> [--forge github|gitlab] [--owner <owner or group>] " \
                      "[--public] [--licence <SPDX id>]",
               intent: "Add a host app to the Workspace under apps/, tracking release/<N>, with its local " \
                       "Bundler config and its databases: an existing one from its URL, or a new one with --new.",
               use_when: "when a host app that already has a repo should be worked on in this Workspace, or " \
                         "(--new) to start a new host app, never by hand with rails new.",
               flows: "none: a person decides which repos a Workspace holds.",
               details: "<url> is the app's git remote; it must have the branch release/<N> of the Workspace's " \
                        "major. Run it anywhere inside the Workspace: it adds the submodule apps/<repo name>, " \
                        "sets Bundler's local path to the app's vendor/bundle, commits .gitmodules and the " \
                        "submodule in the umbrella (push it, or let the next sync push it) and creates the " \
                        "app's _dev and _test databases. Then run bundle install in the app.\n\n" \
                        "With --new the app is created first: rails new with thecore_generators' App template " \
                        "(the version and the Rails this dev image pins, installers included), with every job " \
                        "of the ATOM CI line for its forge; one commit on release/<N>; the repo <name> on the " \
                        "forge through gh or glab and their login (private unless --public), pushed, " \
                        "release/<N> as default branch, protected (changes through pull or merge requests " \
                        "with green CI, no approvals, no force push), stable tags X.Y.Z protected, and on " \
                        "GitHub secret scanning and push protection. Its licence is proprietary, or MIT with " \
                        "--public; --licence names another. The repo goes to --owner (its URL, or a " \
                        "name with --forge), else to WORKSPACE.md's Forge URL, else next to the umbrella's " \
                        "own repo. Nothing is left behind when the generation fails; when the forge refuses " \
                        "something, the app is kept and the error says what is missing. config/master.key " \
                        "is never committed: keep it with the app's secrets."

      def options(opts)
        super
        opts.on("--licence ID", "With --new: the app's own SPDX licence, which its SBOM declares " \
                                "(default: proprietary, or MIT with --public)") do |v|
          @licence = v
        end
      end

      private

      def new_options = super.merge("--licence" => @licence)

      def public_help = "make the repo public (default: private)"

      def generate(name, target)
        Generators.app(File.dirname(dir), name, forge: target.kind, licence: @licence || default_licence)
      end

      # The generator never chooses: a private app is nobody else's to use.
      def default_licence = @public ? "MIT" : "proprietary"

      def next_steps
        say "Next: cd #{@path} && bin/rails db:prepare && bin/rails test, and commit the db/schema.rb it " \
            "writes with your first change. Keep config/master.key, which is not committed, with the app's secrets."
      end
    end
  end
end
