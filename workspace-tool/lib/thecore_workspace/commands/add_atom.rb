# frozen_string_literal: true

require "rbconfig"
require_relative "../add_repo"
require_relative "../gemfile_pin"

module ThecoreWorkspace
  module Commands
    # `add-atom <url> [--app <app>...]`: an existing ATOM joins the Workspace
    # (AddRepo) and, with --app, the named apps' Gemfiles (GemfilePin).
    class AddAtom < AddRepo
      FOLDER = "atoms"
      KIND = "ATOM"
      RAILS = true

      describe name: "add-atom", group: :create, order: 30,
               usage: "add-atom <url> [--app <app>]...",
               intent: "Add an existing ATOM to the Workspace under atoms/, tracking release/<N>, " \
                       "checked out once for every app, and optionally to apps' Gemfiles.",
               use_when: "when an ATOM that already has a repo should be worked on in this Workspace, or " \
                         "(with --app, also when it is already there) when an app starts using it.",
               flows: "none: a person decides which repos a Workspace holds and which ATOMs an app uses.",
               details: "<url> is the ATOM's git remote, with the branch release/<N>. Like add-app: the " \
                        "submodule atoms/<repo name>, Bundler's local path, the umbrella commit, the " \
                        "databases of its dummy app. --app <app> (repeatable, a folder under apps/) adds " \
                        "`gem \"NAME\", \"~> X.Y\"` to the app's Gemfile from the ATOM's gemspec: inside the " \
                        "`source \"...\" do` block of its private gem server (the gemspec's " \
                        "allowed_push_host), created if missing, or at the top level for a rubygems.org " \
                        "ATOM. The app's Gemfile is left for you to bundle install and commit in the app."

      def options(opts)
        opts.on("--app APP", "Also add the ATOM to apps/APP's Gemfile (repeatable)") do |app|
          (@apps ||= []) << app.delete_prefix("apps/").chomp("/")
        end
      end

      private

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

        name, version, host = gemspec
        apps.each { |app| pin(app, name, version, host) }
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

      # The ATOM's gem name, version and private push host, read from its gemspec.
      def gemspec
        specs = Dir[File.join(dir, "*.gemspec")]
        raise Error, "#{@path} has #{specs.size} gemspecs: cannot tell which gem to add" unless specs.size == 1

        out = Shell.run!(RbConfig.ruby, "-e", <<~RUBY, specs.first, chdir: dir)
          spec = Gem::Specification.load(ARGV[0]) or abort "cannot load \#{ARGV[0]}"
          puts spec.name, spec.version, spec.metadata["allowed_push_host"].to_s
        RUBY
        name, version, host = out.lines(chomp: true)
        [name, version, host.to_s.empty? ? nil : host]
      end
    end
  end
end
