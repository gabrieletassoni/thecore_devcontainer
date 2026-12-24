# frozen_string_literal: true

require "fileutils"
require_relative "generators"

module ThecoreWorkspace
  # `--new` of add-app and add-atom (#92): the repo does not exist yet. It is
  # generated in its folder by the thecore_generators the dev image pins, made a
  # git repo on release/<N> with one commit, created and set up on the forge
  # (Forge::Adapter), then added to the Workspace as AddRepo adds an existing
  # one. Included by an AddRepo subclass that defines generate(name, target)
  # and next_steps.
  module NewRepo
    # A folder, repo, compose and gem name at once.
    NAME = /\A[a-z][a-z0-9_-]*\z/

    def options(opts)
      super
      opts.on("--new", "Generate it: the argument is the new repo's name, not a URL") { @new = true }
      opts.on("--forge FORGE", "With --new: github or gitlab (default: the Workspace's forge)") { |v| @forge = v }
      opts.on("--owner OWNER", "With --new: the account or group (or its URL) the repo goes under") { |v| @owner = v }
      opts.on("--public", "With --new: #{public_help}") { @public = true }
    end

    def run(args)
      return create(args) if @new

      given = new_options.compact.keys
      raise UsageError, "#{given.join(', ')} only with --new" unless given.empty?

      super
    end

    private

    # The options that only mean something with --new, as given.
    def new_options
      { "--forge" => @forge, "--owner" => @owner, "--public" => @public }
    end

    def create(args)
      usage! unless args.size == 1
      @root = Workspace.root
      @name = new_name(args.first)
      @path = "#{self.class::FOLDER}/#{@name}"
      check_new!
      refuse_taken_folder!
      target = forge_target
      identity = Git.identity_env
      adapter = Forge.adapter(target).tap { |a| a.check!(public: @public == true) }
      generate_repo(target, identity)
      publish(adapter)
      register(identity)
      create_databases
      next_steps
    end

    def new_name(name)
      return name if name.match?(NAME)

      raise UsageError, "'#{name}' is not a valid name: lowercase letters, digits, '-' and '_', starting with a letter"
    end

    # Hook: what else must hold before anything is generated.
    def check_new!; end

    def branch = "release/#{Workspace.major(@root)}"

    def forge_target
      Forge.resolve(forge: @forge, owner: @owner, root: @root) || raise(UsageError, <<~MESSAGE.tr("\n", " ").strip)
        where does the new repo go? Give --forge github|gitlab --owner <owner or group>, or name the forge once in
        WORKSPACE.md's Forge section, a line `URL: https://<forge host>/<account or group>`
      MESSAGE
    end

    # Generated in place, not cloned back: what is not committed (the app's
    # config/master.key, its installed gems) stays with the developer.
    def generate_repo(target, identity)
      FileUtils.mkdir_p(File.dirname(dir))
      say "Generating #{@path} with thecore_generators #{Generators.version}, Rails #{Generators.rails_version}..."
      generate(@name, target)
      Git.run!(dir, "init", "-q", "-b", branch)
      Bundler.local_path!(dir)
      Git.run!(dir, "add", "-A")
      Git.run!(dir, "commit", "-q", "-m", "chore: new #{self.class::KIND} #{@name} from thecore_generators " \
                                          "#{Generators.version}", env: identity)
      generated = true
    ensure
      FileUtils.rm_rf(dir) unless generated
    end

    def publish(adapter)
      page = adapter.publish(dir, @name, branch: branch, public: @public == true,
                                         checks: adapter.required_checks(dir))
      say "Pushed it to #{page}, set up per the working rules; its first pipeline is running there."
    rescue Error => e
      raise Error, "#{@path} is generated, but its repo on #{adapter.target} is not complete, so it is not in the " \
                   "Workspace yet: #{e.message}. Fix the cause, remove #{@path} (and the repo, if it was created) " \
                   "and run the command again"
    end

    # The repo already in its folder becomes the submodule (AddRepo#add_submodule).
    def register(identity)
      @url = Git.run!(dir, "remote", "get-url", "origin").strip
      add_submodule(branch, identity)
    end
  end
end
