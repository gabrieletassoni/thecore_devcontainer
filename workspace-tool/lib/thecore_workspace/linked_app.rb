# frozen_string_literal: true

require "fileutils"
require_relative "bundler"
require_relative "gemfile_pin"
require_relative "local_excludes"

module ThecoreWorkspace
  # A host app (apps/<app>, or a ticket's worktree of one) as link sees it: the
  # ATOMs its Gemfile.workspace points at their local checkouts. That file
  # evaluates the app's real Gemfile and overrides the linked gems' sources, and
  # Bundler's local `gemfile` setting selects it; the real Gemfile and
  # Gemfile.lock are only ever read (docs/research/workspace-alternative-gemfile.md).
  class LinkedApp
    GEMFILE = "Gemfile.workspace"
    LOCK = "#{GEMFILE}.lock".freeze
    # Bundler's local settings of a linked app. The path is absolute: a relative
    # one is taken from the current folder, not the app. `version system` keeps
    # Bundler from restarting as the version the app's lock was written with,
    # which may be older than 4 and ignore `gemfile` in bin/rails.
    SETTINGS = %w[gemfile version].freeze
    LINK_LINE = /\A  "([^"]+)" => "([^"]+)",\n?\z/

    attr_reader :root, :path

    # Every app of the Workspace, then every worktree with a Gemfile.
    def self.all(root)
      %w[apps worktrees].flat_map do |folder|
        Dir.glob("#{folder}/*/Gemfile", base: root).sort.map { |f| new(root, File.dirname(f)) }
      end
    end

    # The app a developer names: <app>, apps/<app> or worktrees/<folder>.
    def self.find!(root, name)
      path = name.chomp("/")
      path = "apps/#{path}" unless path.include?("/")
      all(root).find { |app| app.path == path } || raise(Error, "no app #{path} with a Gemfile in the Workspace")
    end

    # The apps named with --app, each once, or without any those the block picks.
    def self.chosen(root, names, &)
      return all(root).select(&) if names.empty?

      names.map { |name| find!(root, name) }.uniq(&:path)
    end

    # Yields each app of the plan with its value; one that fails does not stop
    # the others, and all the failures are raised together at the end.
    def self.each_app(plan)
      errors = plan.filter_map do |app, value|
        yield app, value
        nil
      rescue Error => e
        e.message
      end
      raise Error, errors.join("\nthecore-workspace: ") unless errors.empty?
    end

    def initialize(root, path)
      @root = root
      @path = path
    end

    def dir = File.join(root, path)
    def worktree? = path.start_with?("worktrees/")

    # The linked ATOMs: gem name => path from the app.
    def links
      return {} unless File.file?(file(GEMFILE))

      File.readlines(file(GEMFILE)).filter_map { |line| LINK_LINE.match(line)&.captures }.to_h
    end

    def linked?(gem = nil)
      gem ? links.key?(gem) : links.any?
    end

    # Whether the app uses the gem, directly or through another one.
    def uses?(gem)
      lock = file("Gemfile.lock")
      GemfilePin.present?(File.read(file("Gemfile")), gem) ||
        (File.file?(lock) && File.read(lock).match?(/^    #{Regexp.escape(gem)} \(/))
    end

    # Links exactly these ATOMs and installs the bundle. Raises when Bundler
    # fails: the app is then as it was before.
    def write(links)
      before = [GEMFILE, LOCK].to_h { |name| [name, File.file?(file(name)) ? File.binread(file(name)) : nil] }
      LocalExcludes.add(dir, ["/#{GEMFILE}", "/#{LOCK}", *LocalExcludes::BUNDLER])
      File.write(file(GEMFILE), content(links))
      seed_lock
      SETTINGS.zip([file(GEMFILE), "system"]) { |key, value| Bundler.config!(dir, "set", "--local", key, value) }
      return if Bundler.run(dir, "bundle", "install", "--quiet").zero?

      restore(before)
      raise Error, "bundle install failed in #{path} (Bundler's message is above): the app is left as it was. A " \
                   "linked checkout's version must satisfy what the app requires"
    end

    # Back to the real Gemfile and the published gems. Returns the exit code of
    # installing them from the committed lock, which is never written.
    def clear
      reset
      return 0 unless File.file?(file("Gemfile.lock"))

      Bundler.run(dir, "bundle", "install", "--quiet", frozen: true)
    end

    private

    def file(name) = File.join(dir, name)

    def reset
      SETTINGS.each { |key| Bundler.config!(dir, "unset", "--local", key) }
      FileUtils.rm_f([file(GEMFILE), file(LOCK)])
    end

    def restore(before)
      return reset unless before[GEMFILE]

      before.each { |name, text| text ? File.binwrite(file(name), text) : FileUtils.rm_f(file(name)) }
    end

    # Always from the real lock, so every gem that is not linked, one just
    # unlinked included, has the version the app has committed.
    def seed_lock
      real = file("Gemfile.lock")
      File.file?(real) ? FileUtils.cp(real, file(LOCK)) : FileUtils.rm_f(file(LOCK))
    end

    # Bundler evaluates the file twice per install: once with
    # Bundler::Plugin::DSL, which has no `gem`, once with Bundler::Dsl. `super`
    # serves both; a method object captured from `gem` would not.
    def content(links)
      warning = "thecore-workspace: #{path} is LINKED to local ATOMs: #{links.keys.join(', ')} " \
                "(#{GEMFILE}; back to the published gems: thecore-workspace unlink)"
      <<~RUBY
        # Generated by thecore-workspace link: never edit, never commit (git ignores it).
        linked = {
        #{links.map { |gem, target| "  #{gem.inspect} => #{target.inspect}," }.join("\n")}
        }
        $thecore_workspace_warned ||= $stderr.puts(#{warning.inspect}) || true
        define_singleton_method(:gem) do |name, *args|
          if linked.key?(name)
            opts = args.last.is_a?(Hash) ? args.pop : {}
            opts = opts.reject { |k, _| %w[source git github gist bitbucket branch ref tag path glob].include?(k.to_s) }
            args << opts.merge(path: linked[name])
          end
          super(name, *args)
        end
        eval_gemfile File.expand_path("Gemfile", __dir__)
        linked.each_key { |name| gem name unless dependencies.any? { |d| d.name == name } }
      RUBY
    end
  end
end
