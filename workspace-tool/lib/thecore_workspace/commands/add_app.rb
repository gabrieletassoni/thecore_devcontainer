# frozen_string_literal: true

require_relative "../add_repo"

module ThecoreWorkspace
  module Commands
    # `add-app <url>`: an existing host app joins the Workspace (AddRepo).
    class AddApp < AddRepo
      FOLDER = "apps"
      KIND = "app"
      RAILS = true

      describe name: "add-app", group: :create, order: 20,
               usage: "add-app <url>",
               intent: "Add an existing host app to the Workspace under apps/, tracking release/<N>, " \
                       "with its local Bundler config and its databases.",
               use_when: "when a host app that already has a repo should be worked on in this Workspace.",
               flows: "none: a person decides which repos a Workspace holds.",
               details: "<url> is the app's git remote; it must have the branch release/<N> of the Workspace's " \
                        "major. Run it anywhere inside the Workspace: it adds the submodule apps/<repo name>, " \
                        "sets Bundler's local path to the app's vendor/bundle, commits .gitmodules and the " \
                        "submodule in the umbrella (push it, or let the next sync push it) and creates the " \
                        "app's _dev and _test databases. Then run bundle install in the app."
    end
  end
end
