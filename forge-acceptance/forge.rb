# frozen_string_literal: true

require "json"
require "open3"
require "time"

module ForgeAcceptance
  class Error < StandardError; end
  class UsageError < Error; end
  class NotFound < Error; end

  # A repo of the owner, and one CI run of a repo: done once finished, problems its unexpected red
  # jobs (none: green), notes what the reader of a green run should know.
  Repo = Data.define(:name, :created_at)
  Run = Data.define(:url, :done, :problems, :notes)

  # What the flow needs from a forge. A subclass names its CLI and implements:
  #   repos                            every Repo of the owner
  #   delete(name)                     NotFound when there is none; back only once it is deleted
  #   runs(name)                       the Runs of the first push, [] while there is none yet
  #   open_issue(repo, title)          the open issue with exactly that title: its number, or nil
  #   create_issue(repo, title, body)  labelled ISSUE_LABEL; returns its URL
  #   comment_issue(repo, number, body)
  #   check(credential)                before anything is created: the problems of the forge's token
  #                                    ([] when it may run), credential one of CREDENTIAL
  class Forge
    # What the workflow knows of the credential it was to mint: a secret is empty, the forge refused
    # it, a token was minted.
    CREDENTIAL = %w[missing refused minted].freeze
    ISSUE_LABEL = "needs-triage"
    PAGE = 100
    LOG_LINES = 60
    ESCAPES = /\e\[[0-9;?]*[ -\/]*[@-~]/ # a terminal's colours and cursor moves

    attr_reader :owner

    def initialize(owner)
      @owner = owner
    end

    def check(_credential)
      raise UsageError, "check is not for #{self.class::CLI}: its pipeline checks its own token"
    end

    private

    def command = [self.class::CLI, "api"]

    # `<cli> api`: the parsed JSON answer (its text with raw).
    def api(method, endpoint, body = nil, raw: false, flags: [])
      cmd = [*command, "--method", method, *flags]
      cmd += ["--header", "Content-Type: application/json", "--input", "-"] if body
      out, err, status = Open3.capture3(*cmd, endpoint, stdin_data: body ? JSON.generate(body) : "")
      unless status.success?
        raise (err.match?(/\b404\b/) ? NotFound : Error), "#{method} #{endpoint}: #{(err.empty? ? out : err).strip}"
      end
      return out if raw

      out.strip.empty? ? {} : JSON.parse(out)
    rescue Errno::ENOENT
      raise Error, "#{self.class::CLI} is not on PATH"
    rescue JSON::ParserError
      raise Error, "#{method} #{endpoint}: the answer is not JSON"
    end

    # Every item of a paginated list; endpoint without per_page and page, key when the list is wrapped.
    def all(endpoint, key = nil)
      separator = endpoint.include?("?") ? "&" : "?"
      (1..).each_with_object([]) do |page, items|
        answer = api("GET", "#{endpoint}#{separator}per_page=#{PAGE}&page=#{page}")
        list = key ? answer.fetch(key) : answer
        items.concat(list)
        return items if list.size < PAGE
      end
    end

    def log(endpoint) = api("GET", endpoint, raw: true)

    # The repo is about to be deleted, its logs with it: the end of a red job's goes in this run's log.
    def print_log(name, job, endpoint)
      text = log(endpoint).scrub.gsub(ESCAPES, "")
      puts "--- #{name}, #{job}: last #{LOG_LINES} log lines", text.lines.last(LOG_LINES).join
    rescue Error => e
      puts "--- #{name}, #{job}: no log (#{e.message})"
    end
  end
end
