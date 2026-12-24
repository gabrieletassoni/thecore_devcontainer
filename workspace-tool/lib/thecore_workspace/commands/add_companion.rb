# frozen_string_literal: true

require_relative "../add_repo"

module ThecoreWorkspace
  module Commands
    # `add-companion <url>`: an existing companion joins the Workspace (AddRepo).
    class AddCompanion < AddRepo
      FOLDER = "companions"
      KIND = "companion"
      RAILS = false

      describe name: "add-companion", group: :create, order: 40,
               usage: "add-companion <url>",
               intent: "Add an existing companion repo to the Workspace under companions/, " \
                       "tracking its default branch.",
               use_when: "when a companion (thecore_generators, the VS Code extension, thecore_devcontainer, " \
                         "a frontend, ...) should be worked on next to the apps and ATOMs.",
               flows: "none: a person decides which repos a Workspace holds.",
               details: "<url> is the companion's git remote. It adds the submodule companions/<repo name>, " \
                        "following the remote's default branch, and commits it in the umbrella; " \
                        "a companion gets no Bundler config and no databases."
    end
  end
end
