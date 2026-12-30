# frozen_string_literal: true

require_relative "../add_repo"
require_relative "../atom"
require_relative "../atom_dependencies"
require_relative "../gem_server"
require_relative "../gemfile_pin"
require_relative "../new_repo"

module ThecoreWorkspace
  module Commands
    # `add-atom <url> [--app <app>...]`: an existing ATOM joins the Workspace
    # (AddRepo) and, with --app, the named apps' Gemfiles (GemfilePin).
    # `add-atom --new <name>`: a new one is generated, put on the forge and added
    # (NewRepo), touching no app.
    class AddAtom < AddRepo
      include NewRepo

      FOLDER = "atoms"
      KIND = "ATOM"
      PENDING_TRUSTED_PUBLISHERS = "https://rubygems.org/profile/oidc/pending_trusted_publishers"
      RAILS = true

      describe name: "add-atom", group: :create, order: 30,
               usage: "add-atom <url> [--app <app>]... | add-atom --new <name> [--forge github|gitlab] " \
                      "[--owner <owner or group>] [--public] [--with <atom>[,<atom>]... [--versions-from <app>]] " \
                      "[--summary <text>] [--description <text>]",
               intent: "Add an ATOM to the Workspace under atoms/, tracking release/<N>, checked out once for " \
                       "every app: an existing one from its URL, optionally to apps' Gemfiles too, or a new " \
                       "one with --new.",
               use_when: "when an ATOM that already has a repo should be worked on in this Workspace, (with " \
                         "--app, also when it is already there) when an app starts using it, or (--new) to " \
                         "start a new ATOM.",
               flows: "none: a person decides which repos a Workspace holds and which ATOMs an app uses.",
               details: "<url> is the ATOM's git remote, with the branch release/<N>. Like add-app: the " \
                        "submodule atoms/<repo name>, Bundler's local path, the umbrella commit, the " \
                        "databases of its dummy app. --app <app> (repeatable, a folder under apps/) adds " \
                        "`gem \"NAME\", \"~> X.Y\"` to the app's Gemfile from the ATOM's gemspec: inside the " \
                        "`source \"...\" do` block of its private gem server (the gemspec's " \
                        "allowed_push_host), created if missing, or at the top level for a rubygems.org " \
                        "ATOM. The app's Gemfile is left for you to bundle install and commit in the app.\n\n" \
                        "With --new the ATOM is created first, by the thecore_generators this dev image pins " \
                        "(thecore:atom), and put on the forge exactly as add-app --new does (see help " \
                        "add-app). It touches no app's Gemfile: an app gets it later with --app, once a " \
                        "version is published. <name> is the gem's name too, so '-' becomes '_'. --with names the " \
                        "Thecore ATOMs it depends on (gem names, separated by commas): give them now, because " \
                        "its gemspec and also its Dummy app are written for them, and a dependency added to the " \
                        "gemspec later leaves a Dummy app that may not boot. Their versions, `~> X.Y`, are those " \
                        "in the Gemfile.lock of the Workspace's only host app, or of apps/<app> with " \
                        "--versions-from <app>, needed when there are several; no app is changed. The ATOM CI " \
                        "line publishes its gem: to rubygems.org with --public (repo and gem both public), " \
                        "else to the private gem server of WORKSPACE.md's Gem servers section, a line of its " \
                        "own there, `URL: https://<gem server>`. On GitHub a rubygems.org gem needs no API key: " \
                        "the line publishes it through RubyGems trusted publishing, once you register the pending " \
                        "trusted publisher the command prints (and add rubygems-owner to its CI file for the first " \
                        "release). " \
                        "Any other publication needs the gem server's API key in the repo's CI secrets (the ATOM CI " \
                        "line's README names it). The gem's author is the git identity."

      def options(opts)
        super
        opts.on("--summary TEXT", "With --new: the gem's one-line summary") { |v| @summary = v }
        opts.on("--description TEXT", "With --new: the gem's longer description") { |v| @description = v }
        opts.on("--with ATOMS", "With --new: the ATOMs it depends on, separated by commas") do |v|
          (@with ||= []).concat(v.split(",").map(&:strip))
        end
        opts.on("--versions-from APP", "With --with: the host app whose Gemfile.lock gives their versions") do |v|
          @versions_from = v
        end
        opts.on("--app APP", "Also add the ATOM to apps/APP's Gemfile (repeatable)") do |app|
          (@apps ||= []) << app.delete_prefix("apps/").chomp("/")
        end
      end

      private

      def new_options
        super.merge("--summary" => @summary, "--description" => @description, "--with" => @with,
                    "--versions-from" => @versions_from)
      end

      def public_help = "make the repo public and publish the gem to rubygems.org (default: private)"

      # The gem's name, underscored as thecore:atom does.
      def new_name(name) = super.tr("-", "_")

      def check_new!
        raise UsageError, "--app is not for --new: creating an ATOM edits no app" unless apps.empty?
        raise UsageError, "--versions-from is only for --with" if @versions_from && !@with

        @dependencies = @with ? AtomDependencies.new(@root, @with, app: @versions_from).options : {}
        @gem_host = @public ? GemServer::RUBYGEMS : GemServer.private_host(@root)
      end

      def generate(name, target)
        @target = target
        identity = Git.identity_env
        summary = @summary || "Thecore ATOM #{name}"
        description = @description || "#{summary}, a Rails engine for Thecore host apps."
        Generators.atom(File.dirname(dir), name,
                        summary: summary, description: description,
                        author: identity["GIT_AUTHOR_NAME"], email: identity["GIT_AUTHOR_EMAIL"],
                        url: "https://#{target.host}/#{target.owner}/#{name}", forge: target.kind, gem_host: @gem_host,
                        **@dependencies)
      end

      def next_steps
        say "Its gem goes to #{@gem_host}: the ATOM CI line publishes each new version once release/<N> is green, " \
            "#{publishing}\n" \
            "Next: cd #{@path} && bundle install && (cd test/dummy && bin/rails db:prepare) && bundle exec rake test"
      end

      # On GitHub, rubygems.org: trusted publishing (spec #101), so no key; what to register, with the
      # exact values. Anywhere else: the gem server's key.
      def publishing
        unless @gem_host == GemServer::RUBYGEMS && @target.kind == "github"
          return "with that server's API key from the repo's CI secrets (the line's README names it)."
        end

        "through RubyGems trusted publishing: no API key. Before its first release, register a GitHub Actions " \
          "pending trusted publisher on #{PENDING_TRUSTED_PUBLISHERS}: gem name #{@name}, repository owner " \
          "#{@target.owner}, repository name #{@name}, workflow repository gabrieletassoni/thecore, workflow file " \
          "atom-ci.yml, no environment. Then put the ID that page shows for your account as " \
          "`rubygems-owner: \"<ID>\"` under `with:` in .github/workflows/gempush.yml and merge it into release/<N>: " \
          "RubyGems creates a new gem only for a named owner. Until then the runs on release/<N> are red at the " \
          "publication, their last job (`Publish + Tag`), and only there."
      end

      def apps = @apps || []

      def check_apps!
        apps.each do |app|
          next if File.file?(File.join(@root, "apps", app, "Gemfile"))

          raise Error, "no app apps/#{app} with a Gemfile in the Workspace"
        end
      end

      # An ATOM already in the Workspace is fine when there are apps to add it to.
      def already_added?
        return super if apps.empty?

        submodule = Submodule.all(@root).find { |s| s.path == @path }
        return super unless submodule && File.exist?(dir)
        return true if same_remote?(submodule.url)

        raise Error, "#{@path} is already in the Workspace, from #{submodule.url}"
      end

      def same_remote?(url)
        url.chomp("/").delete_suffix(".git") == @url.chomp("/").delete_suffix(".git")
      end

      def after_add
        return if apps.empty?

        atom = Atom.new(@root, @path)
        apps.each { |app| pin(app, atom.gem_name, atom.version, atom.push_host) }
        say "Next, in each app: bundle install, then commit its Gemfile and Gemfile.lock."
      end

      def pin(app, name, version, host)
        gemfile = File.join(@root, "apps", app, "Gemfile")
        text = GemfilePin.add(File.read(gemfile), name: name, version: version, source: host)
        return say("apps/#{app}/Gemfile already has #{name}: unchanged.") unless text

        File.write(gemfile, text)
        where = GemfilePin.private_source?(host) ? "in the source block of #{host}" : "from rubygems.org"
        say "Added #{name} #{GemfilePin.requirement(version)} to apps/#{app}/Gemfile, #{where}."
      end
    end
  end
end
