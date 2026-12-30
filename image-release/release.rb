# frozen_string_literal: true

require "json"
require "open3"
require "optparse"
require "time"
require "tmpdir"
require "uri"
require_relative "registry"

module ImageRelease
  # The four images of one build, bases first; GitLab tests DEV, whose digest names the build.
  IMAGES = %w[thecore-runtime thecore-common vscode-devcontainers-thecore thecore].freeze
  DEV = "vscode-devcontainers-thecore"
  DIGEST = /\Asha256:[0-9a-f]{64}\z/
  VERSION = /\A\d+\.\d{4}\.\d{1,2}\.\d{1,2}\z/

  # GitHub's side: the record main.yml leaves of each candidate, an artifact named after its digest.
  # Only a run of release/3's own main.yml can leave one that counts, and GitHub expires it.
  class Records
    WORKFLOW = ".github/workflows/main.yml"
    BRANCH = "release/3"
    EVENTS = %w[push schedule workflow_dispatch].freeze

    def self.artifact(digest) = "candidate-#{digest.delete_prefix('sha256:')}"

    def initialize(repo)
      @repo = repo
    end

    # The record of the build whose dev image has that digest; an Error says why there is none.
    def find(digest)
      current(digest) or raise Error, "#{digest} is not a current candidate: no #{WORKFLOW} run of #{BRANCH} left a record of it, " \
                                      "or the record expired"
    end

    # The same, nil when there is none.
    def current(digest)
      artifacts = json("actions/artifacts?name=#{self.class.artifact(digest)}&per_page=100").fetch("artifacts").reject { |a| a["expired"] }
      artifact, run = artifacts.map { |a| [a, json("actions/runs/#{a.dig('workflow_run', 'id')}")] }
                               .find { |_, r| release_build?(r) }
      artifact && check(read(artifact.fetch("id")), digest, run)
    end

    # Whether commit sha is an ancestor of the other one, and not it; nil when GitHub no longer has one of them.
    def older?(sha, other)
      sha != other && json("compare/#{other}...#{sha}").fetch("status") == "behind"
    rescue NotFound
      nil
    end

    private

    def release_build?(run)
      run["path"] == WORKFLOW && run["head_branch"] == BRANCH && EVENTS.include?(run["event"]) &&
        run.dig("head_repository", "full_name") == run.dig("repository", "full_name")
    end

    def check(record, digest, run)
      images = record["images"]
      sound = images.is_a?(Hash) && images.keys.sort == IMAGES.sort && images.values.all?(DIGEST) &&
              images[DEV] == digest && record["version"].to_s.match?(VERSION) && record["sha"] == run["head_sha"]
      sound or raise Error, "the record of #{digest} is not the one of that build"
      record
    end

    def read(id)
      Dir.mktmpdir do |dir|
        File.binwrite("#{dir}/record.zip", gh("actions/artifacts/#{id}/zip"))
        out, status = Open3.capture2("unzip", "-p", "#{dir}/record.zip", "candidate.json")
        raise Error, "artifact #{id} holds no candidate.json" unless status.success?

        JSON.parse(out)
      end
    end

    def json(path) = JSON.parse(gh(path))

    def gh(path)
      out, err, status = Open3.capture3("gh", "api", "repos/#{@repo}/#{path}", binmode: true)
      return out if status.success?

      raise err.include?("HTTP 404") ? NotFound : Error, "GitHub, #{path}: #{err.strip}"
    end
  end

  # The candidate tags: MAJOR-candidate-<run>-<attempt> of one build, MAJOR-candidate the latest build.
  class Candidates
    TAG = /\A\d+-candidate-\d+-\d+\z/
    DAY = 24 * 3600

    def initialize(registry)
      @registry = registry
      @major = File.read(File.expand_path("../version", __dir__)).lines.first.strip
    end

    # The digests a build pushed, as the registry has them.
    def record(build, version, sha)
      images = IMAGES.to_h do |image|
        manifest = @registry.manifest(image, "#{latest}-#{build}") or raise Error, "#{image}:#{latest}-#{build} was not pushed"
        [image, manifest.digest]
      end
      { "version" => version, "sha" => sha, "images" => images }
    end

    # The dev image last: once GitLab sees it, the whole build is there.
    def announce(record)
      (IMAGES - [DEV] + [DEV]).each do |image|
        digest = record.fetch("images").fetch(image)
        @registry.tag(image, @registry.manifest(image, digest) || raise(Error, "#{image}@#{digest} is not in the registry"), latest)
        puts "#{image}:#{latest} -> #{digest}"
      end
    end

    def cleanup(days)
      IMAGES.each do |image|
        @registry.tags(image).select { |t| t.name.match?(TAG) && t.updated_at < Time.now - (days * DAY) }.each do |tag|
          @registry.delete_tag(image, tag.name)
          puts "deleted #{image}:#{tag.name}"
        end
      end
    end

    # A candidate still not released, or only in part, after that time: its acceptance is red, nothing
    # tests candidates, or its promotion was refused or cut short.
    def check_overdue(hours)
      candidate = @registry.manifest(DEV, latest) or return
      behind = IMAGES.product(["latest", @major]).reject do |image, tag|
        digest = @registry.manifest(image, latest)&.digest
        digest && digest == @registry.manifest(image, tag)&.digest
      end
      return if behind.empty?

      created = @registry.created(DEV, candidate)
      return if created > Time.now - (hours * 3600)

      raise Error, "the candidate built #{created.iso8601} (#{candidate.digest}) does not hold " \
                   "#{behind.map { |image, tag| "#{image}:#{tag}" }.join(', ')}: its GitLab acceptance is red or did " \
                   "not run, or its promotion was refused or cut short"
    end

    # The latest candidate's digest unless that project already has a pipeline named after it.
    def untested(project)
      candidate = @registry.manifest(DEV, latest) or return
      name = "Candidate #{candidate.digest}"
      query = URI.encode_www_form(source: "parent_pipeline", per_page: 1, name: name)
      out, err, status = Open3.capture3("glab", "api", "projects/#{URI.encode_www_form_component(project)}/pipelines?#{query}")
      raise Error, "GitLab, the pipelines of #{project}: #{err.strip}" unless status.success?

      candidate.digest if JSON.parse(out).empty?
    end

    private

    def latest = "#{@major}-candidate"
  end

  # Moves the release tags to a candidate's digests: the same bytes, never a rebuild.
  class Promotion
    def initialize(registry, records)
      @registry = registry
      @records = records
    end

    # Returns the record. Everything is checked before the first tag moves; an interrupted promotion is
    # completed by running it again.
    def call(digest)
      record = @records.find(digest)
      candidates = record["images"].to_h do |image, d|
        [image, @registry.manifest(image, d) || raise(Error, "#{image}@#{d} is no longer in the registry")]
      end
      tags = release_tags(record["version"])
      check_commit(record, digest, tags)
      moves = tags.flat_map { |tag| IMAGES.map { |image| [image, tag] } }
                  .reject { |image, tag| released?(image, tag, candidates[image]) }
      moves.each do |image, tag|
        @registry.tag(image, candidates[image], tag)
        puts "#{image}:#{tag} -> #{candidates[image].digest}"
      end
      puts "#{digest} already holds the release tags" if moves.empty?
      record
    end

    private

    # A re-run of an old run builds its old commit with a new date, so the dates do not tell. The builds
    # that count are those the release tags name on the dev image, more than one after a promotion cut
    # short. One with no record (expired after 14 days) has no known commit, and holds nothing back: the
    # dates still decide, and a release may not wait on it.
    def check_commit(record, digest, tags)
      released = tags.filter_map { |tag| @registry.manifest(DEV, tag)&.digest }.uniq - [digest]
      released.each do |other|
        sha = @records.current(other)&.fetch("sha")
        case sha && @records.older?(record["sha"], sha)
        when nil then puts "commit of the released #{other} unknown: only the build dates are compared"
        when true
          raise Error, "the candidate's commit #{record['sha']} is older than the released one, #{sha}: " \
                       "push or start a build of the latest commit"
        end
      end
    end

    # The exact version first, the tag every consumer follows last.
    def release_tags(version) = [version, "latest", version.split(".").first]

    def released?(image, tag, candidate)
      current = @registry.manifest(image, tag)
      return false unless current
      return true if current.digest == candidate.digest

      theirs = @registry.created(image, current)
      ours = @registry.created(image, candidate)
      return false if theirs < ours

      raise Error, "#{image}:#{tag} already names a newer build (#{theirs.iso8601}) than the candidate (#{ours.iso8601})"
    end
  end

  # bin/image-release; the usage is in its header.
  class CLI
    def initialize(argv, env: ENV)
      @argv = argv
      @env = env
      @registry = Registry.new(env.fetch("DOCKERUSER", "gabrieletassoni"), env: env)
    end

    def call
      case (command = @argv.shift)
      when "promote" then promote(**options(:digest, output: nil))
      when "record" then record(**options(:build, :sha, :version, :file, output: nil))
      when "announce" then candidates.announce(JSON.parse(File.read(options(:file)[:file])))
      when "cleanup" then candidates.cleanup(number(options(:days)[:days]))
      when "overdue" then candidates.check_overdue(number(options(:hours)[:hours]))
      when "untested" then untested(**options(:project, :file))
      else raise UsageError, "unknown command #{command.inspect}"
      end
      0
    end

    private

    # --name VALUE for each required name and each default's key.
    def options(*required, **defaults)
      found = defaults.dup
      OptionParser.new { |o| [*required, *defaults.keys].each { |n| o.on("--#{n} VALUE") { |v| found[n] = v } } }.parse!(@argv)
      missing = required.reject { |n| found[n] }
      raise UsageError, "missing --#{missing.join(', --')}" if missing.any?
      raise UsageError, "unexpected #{@argv.join(' ')}" if @argv.any?

      found
    end

    def promote(digest:, output:)
      raise UsageError, "--digest takes sha256:<64 hex digits>" unless digest.match?(DIGEST)

      record = Promotion.new(@registry, Records.new(@env.fetch("GITHUB_REPOSITORY"))).call(digest)
      File.write(output, "version=#{record['version']}\nsha=#{record['sha']}\n", mode: "a") if output
    end

    def number(value) = Integer(value, 10, exception: false) || raise(UsageError, "#{value} is not a whole number")

    def candidates = Candidates.new(@registry)

    def record(build:, sha:, version:, file:, output:)
      record = candidates.record(build, version, sha)
      File.write(file, JSON.pretty_generate(record))
      puts JSON.pretty_generate(record)
      File.write(output, "artifact=#{Records.artifact(record['images'][DEV])}\n", mode: "a") if output
    end

    def untested(project:, file:)
      digest = candidates.untested(project)
      puts digest ? "to test: #{digest}" : "no candidate to test"
      File.write(file, "CANDIDATE_DIGEST=#{digest}\n")
    end
  end
end
