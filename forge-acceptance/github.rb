# frozen_string_literal: true

require_relative "forge"

module ForgeAcceptance
  # GitHub through `gh api` (REST).
  class GitHub < Forge
    CLI = "gh"
    # The one red job that is expected: a new ATOM's first push is a release moment, so the ATOM CI
    # line publishes its gem, and the throwaway repo has no API key on purpose. Only its gem push may
    # fail: the line runs that job after every other one is green, and the steps before the push
    # (SBOM, reports, draft release) must have passed too. Names of thecore's atom-ci.yml, atom-ci/v3.
    PUBLISH_JOB = "Publish + Tag"
    PUBLISH_STEP = "Publish the gem"
    FINE = %w[success skipped neutral].freeze

    def repos
      all("user/repos?affiliation=owner,organization_member")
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
    def red_jobs(name, run)
      red = all("repos/#{owner}/#{name}/actions/runs/#{run.fetch('id')}/jobs?filter=latest", "jobs")
            .reject { |job| FINE.include?(job["conclusion"]) }
      return [["the run ended in #{run['conclusion']} with no red job"], []] if red.empty?

      expected, unexpected = red.partition { |job| refused_publication?(job) }
      unexpected.each do |job|
        print_log(name, job["name"], "repos/#{owner}/#{name}/actions/jobs/#{job.fetch('id')}/logs")
      end
      [unexpected.map { |job| "job #{job['name']}: #{job['conclusion']}#{failed_steps(job)}" },
       expected.map { |job| "#{job['name']} stopped at '#{PUBLISH_STEP}', as expected: the repo has no API key" }]
    end

    def refused_publication?(job)
      job["conclusion"] == "failure" && job["name"].end_with?(PUBLISH_JOB) && red_steps(job) == [PUBLISH_STEP]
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
