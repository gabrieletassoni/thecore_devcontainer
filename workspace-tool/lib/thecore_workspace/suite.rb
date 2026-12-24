# frozen_string_literal: true

require_relative "bundler"

module ThecoreWorkspace
  # The test suite of an app or ATOM, run with the commands of the ATOM CI
  # line's test jobs (ci/bin/test, ci/bin/host-test) on the folder's _test
  # database. The line adds only the coverage measurement and its floor.
  class Suite
    ENVIRONMENT = { "RAILS_ENV" => "test" }.freeze

    attr_reader :path

    def initialize(root, path, linked: false)
      @dir = File.join(root, path)
      @path = path
      @linked = linked
    end

    def run
      return @state = :not_run unless File.file?(File.join(@dir, "Gemfile"))

      @state = :passed
      steps.each do |dir, *cmd|
        status = Bundler.run(dir, *cmd, frozen: frozen?, env: ENVIRONMENT)
        next if status.zero?

        @failure = "#{cmd.join(' ')}: exit #{status}"
        break @state = :failed
      end
    end

    def failed? = @state == :failed
    def not_run? = @state == :not_run

    # The state in the summary's words.
    def result
      case @state
      when :failed then "FAILED (#{@failure})"
      when :not_run then "not run: no Gemfile (submodule not initialised?)"
      else @state.to_s
      end
    end

    private

    def atom? = path.start_with?("atoms/")

    # An app that is not linked runs on its committed lock, which is never written.
    def frozen?
      !atom? && !@linked && File.file?(File.join(@dir, "Gemfile.lock"))
    end

    def steps
      install = [@dir, "bundle", "install", "--quiet"]
      return [install, *dummy_database, [@dir, "bundle", "exec", "rake", "test"]] if atom?

      [install, rails(@dir, "db:prepare"), rails(@dir, "test")]
    end

    def dummy_database
      dummy = File.join(@dir, "test/dummy")
      File.directory?(dummy) ? [rails(dummy, "db:create")] : []
    end

    def rails(dir, task)
      [dir, "bundle", "exec", "bin/rails", task]
    end
  end
end
