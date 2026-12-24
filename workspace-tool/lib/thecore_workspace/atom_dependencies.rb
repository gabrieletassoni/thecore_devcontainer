# frozen_string_literal: true

require_relative "linked_app"

module ThecoreWorkspace
  # `add-atom --new --with`: the Thecore ATOMs the new one depends on, each at the
  # version a host app of the Workspace resolves (its real Gemfile.lock, never a
  # link's). thecore:atom reads the same lock and writes the gemspec and the Dummy
  # app; everything is checked here first, before anything is generated or created.
  class AtomDependencies
    GEM = /\A[A-Za-z0-9][A-Za-z0-9._-]*\z/

    # names: the gems of --with; app: the one named with --versions-from, or nil
    # for the Workspace's only app.
    def initialize(root, names, app: nil)
      @names = names.uniq
      bad = @names.grep_v(GEM)
      raise UsageError, "--with takes gem names separated by commas, not '#{bad.join("', '")}'" unless bad.empty?
      raise UsageError, "--with names no ATOM" if @names.empty?

      @app = app ? LinkedApp.find!(root, app) : only_app(root)
      check_resolved!
    end

    # The generator's options.
    def options
      { with: @names.join(","), lockfile: lockfile }
    end

    private

    def lockfile = File.join(@app.dir, "Gemfile.lock")

    def only_app(root)
      apps = LinkedApp.all(root).reject(&:worktree?)
      return apps.first if apps.size == 1
      if apps.empty?
        raise Error, "--with takes the versions from a host app's Gemfile.lock, and no host app is checked out in " \
                     "apps/: add one (add-app) or check one out first"
      end

      raise UsageError, "--with takes the versions from a host app's Gemfile.lock, and the Workspace has " \
                        "#{apps.size}: name one with --versions-from " \
                        "(#{apps.map { |a| File.basename(a.path) }.join(', ')})"
    end

    def check_resolved!
      raise Error, "#{@app.path} has no Gemfile.lock: run bundle install there first" unless File.file?(lockfile)

      lock = File.read(lockfile)
      missing = @names.reject { |name| lock.match?(/^    #{Regexp.escape(name)} \(/) }
      return if missing.empty?

      raise Error, "#{@app.path}'s Gemfile.lock does not have #{missing.join(', ')}: check the name, or add the ATOM " \
                   "to that app first"
    end
  end
end
