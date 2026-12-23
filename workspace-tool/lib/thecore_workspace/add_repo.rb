# frozen_string_literal: true

require "fileutils"
require_relative "workspace"
require_relative "submodule"

module ThecoreWorkspace
  # What add-app, add-atom and add-companion share: an existing repo becomes a
  # submodule of the umbrella in its folder (apps/, atoms/, companions/),
  # tracking release/<N> (apps, ATOMs) or its default branch (companions),
  # committed in the umbrella; an app or ATOM also gets its local Bundler config
  # and its databases. A subclass says which with FOLDER, KIND and RAILS.
  class AddRepo < Command
    # Bundler installs each app's and ATOM's gems inside it, kept out of git by
    # the submodule's own info/exclude (the real .gitignore is the repo's).
    BUNDLE_PATH = "vendor/bundle"
    EXCLUDES = ["/.bundle/", "/#{BUNDLE_PATH}/"].freeze

    def run(args)
      usage! unless args.size == 1
      @root = Workspace.root
      @url = args.first
      @path = "#{self.class::FOLDER}/#{repo_name(@url)}"
      identity = Git.identity_env
      check_apps!
      if already_added?
        say "#{@path} is already in the Workspace."
      else
        add(identity)
      end
      after_add
      create_databases if rails?
    end

    private

    def rails? = self.class::RAILS

    def dir = File.join(@root, @path)

    # Hooks for add-atom's --app.
    def check_apps!; end
    def after_add; end

    def already_added?
      return false unless File.exist?(dir) || Submodule.all(@root).any? { |s| s.path == @path }

      raise Error, "#{@path} already exists in the Workspace"
    end

    def repo_name(url)
      name = File.basename(url.chomp("/"), ".git")
      return name if name.match?(/\A[A-Za-z0-9][A-Za-z0-9._-]*\z/)

      raise UsageError, "cannot tell the repo's name from '#{url}'"
    end

    def add(identity)
      branch = rails? ? "release/#{Workspace.major(@root)}" : nil
      check_branch!(branch) if branch
      add_submodule(branch, identity)
    end

    # The submodule and its umbrella commit: cloned from @url, or the repo
    # already in the folder (NewRepo), whose git folder moves under the umbrella's.
    def add_submodule(branch, identity)
      Git.run!(@root, "submodule", "add", "-q", *(branch ? ["-b", branch] : []), "--", @url, @path)
      Git.run!(@root, "submodule", "absorbgitdirs", "--", @path)
      bundler_config if rails?
      Git.run!(@root, "commit", "-q", "-m", "chore(workspace): add #{self.class::KIND} #{File.basename(@path)}",
               "--", ".gitmodules", @path, env: identity)
      say "Added #{@path} from #{@url}, tracking #{branch || 'its default branch'}, and committed it in the umbrella."
    end

    def check_branch!(branch)
      _out, err, status = Open3.capture3("git", "ls-remote", "--exit-code", "--heads", @url, branch)
      return if status.success?

      raise Error, "#{@url} has no branch #{branch}: a host app or ATOM of this Workspace tracks #{branch}" \
        if status.exitstatus == 2

      raise Error, "cannot read #{@url}: #{err.strip}"
    end

    # The local Bundler config: gems in the repo's own vendor/bundle (the dev
    # image's global path belongs to the old single-app layout).
    def bundler_config
      return unless File.file?(File.join(dir, "Gemfile"))

      Shell.run!("bundle", "config", "set", "--local", "path", BUNDLE_PATH,
                 env: { "BUNDLE_APP_CONFIG" => nil, "BUNDLE_GEMFILE" => nil }, chdir: dir)
      exclude = Git.run!(dir, "rev-parse", "--path-format=absolute", "--git-path", "info/exclude").strip
      FileUtils.mkdir_p(File.dirname(exclude))
      listed = File.file?(exclude) ? File.readlines(exclude, chomp: true) : []
      File.open(exclude, "a") { |f| (EXCLUDES - listed).each { |l| f.puts l } }
    end

    def create_databases
      out = Shell.run!(Environment.script("thecore-workspace-db.sh"), "create", dir)
      say out unless out.strip.empty?
    rescue Error => e
      raise Error, "#{@path} is in the Workspace, but its databases were not created (#{e.message}); " \
                   "run `thecore-workspace db create #{@path}` once the Workspace's Postgres is up"
    end
  end
end
