# frozen_string_literal: true

require_relative "forge"

module ForgeAcceptance
  # GitHub through `gh api` (REST), with the token of the acceptance's GitHub App, installed on the
  # organisation that is the owner and holds nothing but throwaway repos (spec #101).
  class GitHub < Forge
    CLI = "gh"
    # The one red job that is expected: a new ATOM's first push is a release moment, so the ATOM CI
    # line publishes its gem, and the throwaway gem is never registered anywhere on purpose. Only the
    # publish job may fail, at one step: the line runs it after every other job is green, and the
    # steps before (SBOM, reports, draft release) must have passed too. With no API key the line asks
    # RubyGems for a trusted-publishing credential, refused for want of a trusted publisher (#106);
    # an ATOM still passing a key stops at the gem push itself. Names of thecore's atom-ci.yml,
    # atom-ci/v3; each red step maps to why it is expected.
    PUBLISH_JOB = "Publish + Tag"
    EXPECTED_STEPS = {
      "Get a RubyGems credential" => "the gem has no trusted publisher",
      "Publish the gem" => "the repo has no API key"
    }.freeze
    FINE = %w[success skipped neutral].freeze
    # The App and the Actions secrets of thecore_devcontainer it mints its tokens from (#102, #104).
    APP = "thecore-acceptance-nightly"
    APP_SECRETS = "the Actions secrets ACCEPTANCE_APP_ID and ACCEPTANCE_APP_PRIVATE_KEY"

    # The owner is the acceptance's organisation: its App's token is no user, so never user/*.
    def repos
      all("orgs/#{owner}/repos?type=all")
        .select { |r| r.fetch("full_name").split("/").first.casecmp?(owner) }
        .map { |r| Repo.new(name: r.fetch("name"), created_at: Time.parse(r.fetch("created_at"))) }
    end

    def delete(name)
      api("DELETE", "repos/#{owner}/#{name}")
    end

    def runs(name)
      all("repos/#{owner}/#{name}/actions/runs?event=push", "workflow_runs").map do |run|
        done = run.fetch("status") == "completed"
        problems, notes = done && run["conclusion"] != "success" ? red_jobs(name, run) : [[], []]
        Run.new(url: run.fetch("html_url"), done: done, problems: problems, notes: notes)
      end
    end

    # The token must be the App's (an installation token: a personal one could reach real repos) and
    # reach no repo outside the owner, the organisation that holds only throwaway repos.
    def check(credential)
      problem = credential_problem(credential)
      return [problem] if problem

      names = all("installation/repositories", "repositories").map { |r| r.fetch("full_name") }
      outside = names.reject { |n| n.split("/").first.casecmp?(owner) }
      outside.empty? ? [] : ["the App #{APP} reaches repos outside #{owner}: #{outside.join(', ')}"]
    rescue Error => e
      # gh ends its message with the status: 401 for a token GitHub does not take (expired, revoked).
      return ["GitHub refused the App token for #{owner}: #{e.message}"] if e.message.include?("HTTP 401")

      ["the token is not a GitHub App installation token: #{e.message}"]
    end

    def open_issue(repo, title)
      issue = all("repos/#{repo}/issues?state=open").find { |i| i["title"] == title && !i.key?("pull_request") }
      issue&.fetch("number")
    end

    def create_issue(repo, title, body)
      api("POST", "repos/#{repo}/issues", { "title" => title, "body" => body, "labels" => [ISSUE_LABEL] })
        .fetch("html_url")
    end

    def comment_issue(repo, number, body)
      api("POST", "repos/#{repo}/issues/#{number}/comments", { "body" => body }).fetch("html_url")
    end

    private

    # [problems, notes] of a run that did not end in success.
    def credential_problem(credential)
      case credential
      when "missing" then "#{APP_SECRETS} are missing or empty: no App token was minted"
      when "refused"
        "GitHub refused the App credential (#{APP_SECRETS}): no token for #{owner}. Is the key still one of " \
        "the App #{APP}'s, and is the App installed on #{owner}, on all its repos?"
      end
    end

    def red_jobs(name, run)
      red = all("repos/#{owner}/#{name}/actions/runs/#{run.fetch('id')}/jobs?filter=latest", "jobs")
            .reject { |job| FINE.include?(job["conclusion"]) }
      return [["the run ended in #{run['conclusion']} with no red job"], []] if red.empty?

      expected, unexpected = red.partition { |job| refused_publication?(job) }
      unexpected.each do |job|
        print_log(name, job["name"], "repos/#{owner}/#{name}/actions/jobs/#{job.fetch('id')}/logs")
      end
      [unexpected.map { |job| "job #{job['name']}: #{job['conclusion']}#{failed_steps(job)}" },
       expected.map do |job|
         step = red_steps(job).first
         "#{job['name']} stopped at '#{step}', as expected: #{EXPECTED_STEPS.fetch(step)}"
       end]
    end

    def refused_publication?(job)
      job["conclusion"] == "failure" && job["name"].end_with?(PUBLISH_JOB) &&
        red_steps(job).size == 1 && EXPECTED_STEPS.key?(red_steps(job).first)
    end

    def red_steps(job)
      (job["steps"] || []).reject { |s| FINE.include?(s["conclusion"]) }.map { |s| s["name"] }
    end

    def failed_steps(job)
      steps = red_steps(job)
      steps.empty? ? "" : " (#{steps.join(', ')})"
    end
  end
end
