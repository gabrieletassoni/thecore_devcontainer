# frozen_string_literal: true

require "rbconfig"

module ThecoreWorkspace
  # An ATOM checked out in the Workspace: its folder atoms/<repo> and the gem
  # its gemspec defines (the two names may differ: atom-one, atom_one).
  class Atom
    Gemspec = Data.define(:name, :version, :push_host)

    attr_reader :root, :path

    # The ATOM a developer names by its folder (with or without atoms/) or gem.
    def self.find!(root, name)
      folder = name.delete_prefix("atoms/").chomp("/")
      dir = File.join(root, "atoms", folder)
      dir = Dir[File.join(root, "atoms", "*", "#{folder}.gemspec")].map { |f| File.dirname(f) }.first \
        unless !folder.empty? && File.directory?(dir)
      raise Error, "no ATOM #{name} in the Workspace's atoms/ (add-atom adds it)" unless dir

      new(root, "atoms/#{File.basename(dir)}")
    end

    def initialize(root, path)
      @root = root
      @path = path
    end

    def dir = File.join(root, path)
    def gem_name = gemspec.name
    def version = gemspec.version

    # The private gem server its gemspec publishes to, or nil.
    def push_host = gemspec.push_host

    private

    def gemspec
      @gemspec ||= begin
        specs = Dir[File.join(dir, "*.gemspec")]
        raise Error, "#{path} has #{specs.size} gemspecs: cannot tell which gem it is" unless specs.size == 1

        out = Shell.run!(RbConfig.ruby, "-e", <<~RUBY, specs.first, chdir: dir)
          spec = Gem::Specification.load(ARGV[0]) or abort "cannot load \#{ARGV[0]}"
          puts spec.name, spec.version, spec.metadata["allowed_push_host"].to_s
        RUBY
        name, version, host = out.lines(chomp: true)
        Gemspec.new(name: name, version: version, push_host: host.to_s.empty? ? nil : host)
      end
    end
  end
end
