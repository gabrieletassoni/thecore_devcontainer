# frozen_string_literal: true

require "open3"

module ThecoreWorkspace
  # One submodule of the umbrella (an app, an ATOM or a companion) and its state
  # against the branch it tracks, as `status` shows it and `sync` moves it.
  class Submodule
    # What a submodule's checkout looks like next to origin's tracked branch.
    State = Struct.new(:branch, :head, :head_branch, :dirty, :remote, :behind, :ahead, :recorded, keyword_init: true) do
      def off_branch? = !head_branch.nil? && head_branch != branch
      def detached? = head_branch.nil?
      def moved? = head != recorded

      # The words for the state, in the order a developer acts on them (status).
      def flags
        {
          "dirty" => dirty, "off-branch (on #{head_branch})" => off_branch?, "detached" => detached?,
          "no origin/#{branch}" => remote.nil?, "unpushed #{ahead}" => ahead.positive?,
          "behind #{behind}" => behind.positive?, "not recorded" => moved?
        }.select { |_word, applies| applies }.keys
      end
    end

    attr_reader :root, :name, :path

    # Every submodule listed in the umbrella's .gitmodules, in path order.
    def self.all(root)
      out, _err, status = Open3.capture3("git", "-C", root, "config", "-f", ".gitmodules", "--get-regexp",
                                         '^submodule\..*\.path$')
      return [] unless status.success?

      out.lines.filter_map do |line|
        key, path = line.chomp.split(" ", 2)
        new(root, key.delete_prefix("submodule.").delete_suffix(".path"), path)
      end.sort_by(&:path)
    end

    def initialize(root, name, path)
      @root = root
      @name = name
      @path = path
    end

    def dir
      File.join(root, path)
    end

    def url
      gitmodules("url")
    end

    def initialised?
      File.exist?(File.join(dir, ".git"))
    end

    # Fetches origin; false when it failed (offline, no access).
    def fetch
      !git("fetch", "-q", "origin").nil?
    end

    # The branch the submodule follows: .gitmodules' branch ("." is the
    # umbrella's own), else origin's default branch (companions).
    def tracked_branch
      @tracked_branch ||= case (configured = gitmodules("branch"))
                          when "." then capture(root, "symbolic-ref", "--short", "HEAD")
                          when nil then default_branch
                          else configured
                          end
    end

    def state
      branch = tracked_branch
      remote = branch && git("rev-parse", "-q", "--verify", "refs/remotes/origin/#{branch}^{commit}")
      State.new(branch: branch, head: git("rev-parse", "HEAD"),
                head_branch: git("symbolic-ref", "-q", "--short", "HEAD"),
                dirty: !git("status", "--porcelain").to_s.empty?, remote: remote,
                behind: remote ? count("HEAD..#{remote}") : 0, ahead: remote ? count("#{remote}..HEAD") : 0,
                recorded: capture(root, "rev-parse", "-q", "--verify", "HEAD:#{path}"))
    end

    # git in the submodule: its stdout, stripped, or nil when it fails.
    def git(*)
      capture(dir, *)
    end

    private

    def default_branch
      ref = git("symbolic-ref", "-q", "--short", "refs/remotes/origin/HEAD")
      return ref.delete_prefix("origin/") if ref

      git("ls-remote", "--symref", "origin", "HEAD").to_s[%r{\Aref: refs/heads/(\S+)\s+HEAD}, 1]
    end

    def count(range)
      git("rev-list", "--count", range).to_i
    end

    def gitmodules(key)
      capture(root, "config", "-f", ".gitmodules", "--get", "submodule.#{name}.#{key}")
    end

    def capture(dir, *)
      out, _err, status = Open3.capture3("git", "-C", dir, *)
      status.success? ? out.strip : nil
    end
  end
end
