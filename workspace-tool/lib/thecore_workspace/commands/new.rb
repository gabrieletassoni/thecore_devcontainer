# frozen_string_literal: true

require "fileutils"

module ThecoreWorkspace
  module Commands
    # `new <name> [--forge github|gitlab] [--owner ...] [--public]`: a Workspace,
    # rendered, stamped and committed; with a forge, also its umbrella repo
    # there, pushed and set up (Forge, #91).
    class New < Command
      describe name: "new", group: :create, order: 10,
               usage: "new <name> [--forge github|gitlab --owner <owner or group>] [--public]",
               intent: "Create a new Workspace folder in the layout, as a git repo on release/<N>, " \
                       "with its generated files and version stamp.",
               use_when: "once per Workspace, from the folder that will hold it; for the very first one, " \
                         "run it with the bootstrap docker run one-liner (the Workspace guide and " \
                         "thecore_devcontainer's README give it), then open the Workspace's devcontainer.",
               flows: "none: a person starts a Workspace; no skill flow creates one.",
               details: "<name> is the folder created in the current directory and the devcontainer's " \
                        "compose project: lowercase letters, digits, '-' and '_'. The folder must not exist " \
                        "or be empty. The first commit is yours: git's user.name and user.email, or " \
                        "GIT_AUTHOR_NAME and GIT_AUTHOR_EMAIL. The devcontainer is pinned to the exact " \
                        "dev image version this tool comes from; update moves it.\n\n" \
                        "With --owner (and --forge, unless --owner is the full URL of the account or group " \
                        "on its forge), the Workspace also gets its umbrella repo <name> there, " \
                        "through gh or glab and their login: created (private unless --public), pushed, " \
                        "release/<N> as default branch, protected (changes through pull or merge requests, no " \
                        "approvals, no force push; Maintainers may also push directly, for sync), stable tags " \
                        "X.Y.Z protected, and on GitHub secret scanning and push protection turned on. GitHub's free " \
                        "plan protects public repos only: a private one is refused there before anything is written. " \
                        "A plain GitLab owner is on $GITLAB_HOST, else gitlab.com. If the forge step fails after the " \
                        "Workspace was written, the local Workspace is kept and the error says what is missing."

      def options(opts)
        opts.on("--forge FORGE", "github or gitlab: create the umbrella repo there (needs --owner)") { |v| @forge = v }
        opts.on("--owner OWNER", "The account or group (or its URL) the umbrella repo goes under") { |v| @owner = v }
        opts.on("--public", "Make the umbrella repo public (default: private)") { @public = true }
      end

      def run(args)
        usage! unless args.size == 1
        name = args.first
        Renderer.check_name!(name)
        target = File.expand_path(name)
        check_target!(target)
        identity = Git.identity_env
        adapter = forge_adapter
        created = !File.exist?(target)
        begin
          create(target, name, identity)
        rescue StandardError
          FileUtils.rm_rf(target) if created
          raise
        end
        publish(adapter, target, name) if adapter
        next_steps(target)
      end

      private

      # The forge adapter of --forge/--owner, checked (logged in, owner found,
      # plan good enough) before anything is written; nil for a local-only Workspace.
      def forge_adapter
        forge = Forge.resolve(forge: @forge, owner: @owner)
        raise UsageError, "--public needs --owner: it is about the forge's repo" if @public && !forge
        return nil unless forge

        Forge.adapter(forge).tap { |adapter| adapter.check!(public: @public == true) }
      end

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
        DevImage.pin!(target, version, major) if DevImage.version?(version)
        Stamp.write(target, version: version, name: name, major: major, files: files)
        Git.run!(target, "add", "-A")
        Git.run!(target, "commit", "-q", "-m",
                 "chore(workspace): new Workspace #{name} from thecore_devcontainer #{version}", env: identity)
        say "Created the Workspace #{name} in #{target} (Thecore #{major}, thecore_devcontainer #{version}), " \
            "branch release/#{major}."
      end

      def publish(adapter, target, name)
        url = adapter.publish(target, name, branch: "release/#{Environment.major}", public: @public == true,
                                            direct_push: true)
        say "Pushed it to #{url}, set up per the working rules."
      rescue Error => e
        raise Error, "the Workspace is created in #{target}, but its repo on #{adapter.target} is not " \
                     "complete: #{e.message}"
      end

      def next_steps(target)
        say "Next: open it in VS Code and reopen it in its container, or " \
            "`devcontainer up --workspace-folder #{target}`."
      end
    end
  end
end
