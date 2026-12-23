# frozen_string_literal: true

require "fileutils"

module ThecoreWorkspace
  module Commands
    # `new <name>`: a local Workspace, rendered, stamped and committed.
    # Forge creation (--forge/--owner) comes with the forge adapters (#91).
    class New < Command
      describe name: "new", group: :create, order: 10,
               usage: "new <name>",
               intent: "Create a new Workspace folder in the layout, as a git repo on release/<N>, " \
                       "with its generated files and version stamp.",
               use_when: "once per Workspace, from the folder that will hold it; for the very first one, " \
                         "run it with the bootstrap docker run one-liner (the Workspace guide and " \
                         "thecore_devcontainer's README give it), then open the Workspace's devcontainer.",
               flows: "none: a person starts a Workspace; no skill flow creates one.",
               details: "<name> is the folder created in the current directory and the devcontainer's " \
                        "compose project: lowercase letters, digits, '-' and '_'. The folder must not exist " \
                        "or be empty. The first commit is yours: git's user.name and user.email, or " \
                        "GIT_AUTHOR_NAME and GIT_AUTHOR_EMAIL."

      def run(args)
        usage! unless args.size == 1
        name = args.first
        Renderer.check_name!(name)
        target = File.expand_path(name)
        check_target!(target)
        identity = Git.identity_env
        created = !File.exist?(target)
        begin
          create(target, name, identity)
        rescue StandardError
          FileUtils.rm_rf(target) if created
          raise
        end
      end

      private

      def check_target!(target)
        return unless File.exist?(target)
        return if File.directory?(target) && Dir.empty?(target)

        raise Error, "#{target} already exists and is not an empty folder"
      end

      def create(target, name, identity)
        major = Environment.major
        version = Environment.version
        FileUtils.mkdir_p(target)
        Git.run!(target, "init", "-q", "-b", "release/#{major}")
        files = Renderer.render(target, name, major)
        Stamp.write(target, version: version, name: name, major: major, files: files)
        Git.run!(target, "add", "-A")
        Git.run!(target, "commit", "-q", "-m",
                 "chore(workspace): new Workspace #{name} from thecore_devcontainer #{version}", env: identity)
        say "Created the Workspace #{name} in #{target} (Thecore #{major}, thecore_devcontainer #{version}), " \
            "branch release/#{major}."
        say "Next: open it in VS Code and reopen it in its container, or " \
            "`devcontainer up --workspace-folder #{target}`."
      end
    end
  end
end
