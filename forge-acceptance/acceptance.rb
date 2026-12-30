# frozen_string_literal: true

require "fileutils"
require "optparse"
require "tmpdir"
require_relative "forge"
require_relative "github"
require_relative "gitlab"

# Nightly forge acceptance, the forge-neutral part: see bin/forge-acceptance.
module ForgeAcceptance
  FORGES = { "github" => GitHub, "gitlab" => GitLab }.freeze

  # The throwaway repos. The token can delete every repo of its owner, so nothing is ever deleted
  # unless its whole name has the shape made here (an ATOM's name turns '-' into '_').
  module Names
    ID = /\Ar\d+a\d+\z/
    THROWAWAY = /\Aws[-_]acceptance[-_]r\d+a\d+(?:[-_](?:app|atom))?\z/

    module_function

    def umbrella(id) = "ws-acceptance-#{id}"
    def app(id) = "#{umbrella(id)}-app"
    def atom(id) = "#{umbrella(id)}-atom".tr("-", "_")
    def all(id) = [umbrella(id), app(id), atom(id)]
    def throwaway?(name) = name.match?(THROWAWAY)
  end

  # Deletes throwaway repos and nothing else.
  class Cleaner
    # Older ones were left by a run that died before its own cleanup; newer ones may be in use.
    STALE = 24 * 60 * 60

    def initialize(forge)
      @forge = forge
    end

    # The repos of run id, by name: a listing may not show a repo created a moment ago.
    def of(id) = delete(Names.all(id))

    def stale
      delete(@forge.repos.select { |r| Names.throwaway?(r.name) && r.created_at < Time.now - STALE }.map(&:name))
    end

    private

    # Returns what could not be deleted, one problem each: one failure never keeps the others.
    def delete(names)
      names.filter_map do |name|
        raise Error, "refusing to delete #{name}: not a throwaway repo" unless Names.throwaway?(name)

        @forge.delete(name)
        puts "Deleted #{@forge.owner}/#{name}."
      rescue NotFound
        nil
      rescue Error => e
        "#{name} was NOT deleted, delete it by hand: #{e.message}"
      end
    end
  end

  # One acceptance run: create, wait, delete. Returns the problems found, [] when green.
  class Acceptance
    # Where a private ATOM would publish its gem: add-atom --new needs a server in WORKSPACE.md, and no
    # throwaway gem may ever reach a real one, so a name that never resolves (RFC 2606).
    GEM_SERVER = "https://gems.example.invalid"

    def initialize(forge, options)
      @forge = forge
      @kind = options.fetch(:forge)
      @id = options.fetch(:id)
      @public = options[:public]
      @timeout = options.fetch(:timeout) * 60
      @poll = options.fetch(:poll)
      @cleaner = Cleaner.new(forge)
      @problems = []
    end

    def call
      @problems.concat(@cleaner.stale)
      begin
        Dir.mktmpdir("ws-acceptance") { |dir| wait_for(create(dir)) }
      rescue Error => e
        @problems << e.message
      ensure
        # also on a signal or a bug: the repos never outlive the run
        @problems.concat(@cleaner.of(@id))
      end
      @problems
    end

    private

    # The Workspace, then its app and its ATOM, each tried even when the other fails. Returns the
    # repos whose first run must be green (the umbrella has no CI).
    def create(dir)
      return [] unless workspace("new", Names.umbrella(@id), dir: dir)

      root = File.join(dir, Names.umbrella(@id))
      name_gem_server(File.join(root, "WORKSPACE.md")) unless @public
      { "add-app" => Names.app(@id), "add-atom" => Names.atom(@id) }.filter_map do |command, name|
        name if workspace(command, "--new", name, dir: root)
      end
    end

    def name_gem_server(file)
      text = File.read(file)
      named = text.sub(/^## Gem servers\n/, "\\0\nURL: #{GEM_SERVER}\n")
      raise Error, "WORKSPACE.md has no Gem servers section" if named == text

      File.write(file, named)
    end

    def workspace(*args, dir:)
      cmd = ["thecore-workspace", *args, "--forge", @kind, "--owner", @forge.owner, *("--public" if @public)]
      puts "$ #{cmd.join(' ')}"
      $stdout.flush
      return true if system(*cmd, chdir: dir)

      @problems << "`#{cmd.first(cmd.index('--forge')).join(' ')}` failed"
      false
    end

    # A failed call while waiting (a 502, a rate limit) is retried until the time is up.
    def wait_for(names)
      deadline = now + @timeout
      until names.empty?
        last = {}
        names -= names.select { |name| finished?(name, last) }
        break if names.empty?

        if now > deadline
          names.each { |n| @problems << "#{n}: no finished first run after #{@timeout / 60} minutes (#{last[n]})" }
          break
        end
        sleep @poll
      end
    end

    # True once every run of the first push is over, its result noted; else why not goes in last.
    def finished?(name, last)
      runs = @forge.runs(name)
      waiting = runs.reject(&:done)
      if runs.empty? || waiting.any?
        last[name] = runs.empty? ? "it never started" : "still running: #{waiting.map(&:url).join(', ')}"
        return false
      end

      runs.each { |run| settle(name, run) }
      true
    rescue Error => e
      last[name] = e.message
      false
    end

    def settle(name, run)
      run.notes.each { |note| puts "#{name}: #{note}" }
      puts "#{name}: first run #{run.problems.empty? ? 'green' : 'RED'} (#{run.url})"
      @problems.concat(run.problems.map { |problem| "#{name}: #{problem}" })
    end

    def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  end

  # The one issue of the red nights.
  class Report
    TITLE = "Nightly forge acceptance is red"

    def initialize(forge, repo)
      @forge = forge
      @repo = repo
    end

    def call(run_url, summary)
      number = @forge.open_issue(@repo, TITLE)
      return @forge.comment_issue(@repo, number, "Red again: #{run_url}\n\n#{summary}") if number

      @forge.create_issue(@repo, TITLE, <<~BODY)
        The forge acceptance failed: #{run_url}

        #{summary}

        It creates a Workspace, an app and an ATOM with `thecore-workspace` in throwaway repos and waits for
        their first CI run to be green. Those repos are deleted: the end of each red job's log is in the run's
        log. Nothing is held back by hand: each build passes its own acceptance before thecore_devcontainer
        releases it, so a fix goes out as soon as it passes (docs/agents/build-and-release.md, "Release path").
        Later red runs comment here; close this once a run is green.
      BODY
    end
  end

  # Arguments to work.
  class CLI
    COMMANDS = { "run" => %i[owner id], "cleanup" => %i[owner id], "check" => %i[owner credential],
                 "report" => %i[repo run_url] }.freeze

    def initialize(argv)
      @options = { timeout: 45, poll: 20 }
      @command, *rest = parser.parse(argv)
      raise UsageError, "give one command: #{COMMANDS.keys.join(', ')}" unless COMMANDS.key?(@command) && rest.empty?

      missing = [:forge, *COMMANDS[@command]].reject { |key| @options[key].to_s != "" }
      raise UsageError, "#{@command} needs --#{missing.first.to_s.tr('_', '-')}" if missing.any?
    end

    def call
      forge = FORGES.fetch(@options[:forge]).new(@options[:owner])
      case @command
      when "run" then finish(Acceptance.new(forge, @options).call)
      when "cleanup" then finish(Cleaner.new(forge).of(@options[:id]))
      when "check" then passed(forge.check(@options[:credential]))
      when "report"
        puts "Reported in #{Report.new(forge, @options[:repo]).call(@options[:run_url], summary)}"
        0
      end
    end

    private

    def parser
      OptionParser.new do |opts|
        opts.on("--forge FORGE", FORGES.keys) { |v| @options[:forge] = v }
        opts.on("--owner OWNER") { |v| @options[:owner] = v }
        opts.on("--id ID", Names::ID) { |v| @options[:id] = v }
        opts.on("--public") { @options[:public] = true }
        opts.on("--timeout MINUTES", Integer) { |v| @options[:timeout] = v }
        opts.on("--poll SECONDS", Float) { |v| @options[:poll] = v }
        opts.on("--repo REPO") { |v| @options[:repo] = v }
        opts.on("--run-url URL") { |v| @options[:run_url] = v }
        opts.on("--summary FILE") { |v| @options[:summary] = v }
        opts.on("--credential STATE", Forge::CREDENTIAL) { |v| @options[:credential] = v }
      end
    end

    # A passed check leaves the summary to the run.
    def passed(problems)
      return finish(problems) if problems.any?

      puts "The token reaches #{@options[:owner]} only."
      0
    end

    def finish(problems)
      text = problems.empty? ? "Green.\n" : problems.map { |p| "- #{p}\n" }.join
      puts text
      write_summary(text)
      problems.empty? ? 0 : 1
    end

    def write_summary(text)
      File.write(@options[:summary], text) if @options[:summary]
    end

    # What the run wrote; a run that died before writing says so.
    def summary
      file = @options[:summary]
      text = file && File.file?(file) ? File.read(file).strip : ""
      text.empty? ? "It stopped before its checks: see the run's log." : text[0, 20_000]
    end
  end
end
