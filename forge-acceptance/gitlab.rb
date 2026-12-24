# frozen_string_literal: true

require "erb"
require_relative "forge"

module ForgeAcceptance
  # GitLab through `glab api` (REST v4) on $GITLAB_HOST (a host or its URL, else gitlab.com), as
  # thecore-workspace does. The owner is a group, its throwaway projects directly in it. The group's
  # ATOM_CI_PUBLISH_DRY_RUN variable (forge-acceptance/gitlab-ci.yml) keeps a new ATOM's first
  # pipeline from pushing its gem, so here no red job is ever expected.
  class GitLab < Forge
    CLI = "glab"
    # "manual": a pipeline that waits for a person is not green either.
    FINISHED = %w[success failed canceled skipped manual].freeze
    RED = %w[failed canceled].freeze
    # GitLab deletes in the background: how long to wait for it, and how often to look, in seconds.
    DELETION = 120
    DELETION_POLL = 1

    # By path, the part of the URL. Projects already marked for deletion are GitLab's to finish.
    def repos
      all("groups/#{escape(owner)}/projects?with_shared=false")
        .reject { |p| marked?(p) }
        .map { |p| Repo.new(name: p.fetch("path"), created_at: Time.parse(p.fetch("created_at"))) }
    end

    # Where GitLab only marks a project (delayed deletion), a second call removes it at once; an
    # instance that forbids that removes it by itself later.
    def delete(name)
      found = api("GET", project(name))
      id = found.fetch("id")
      api("DELETE", "projects/#{id}") unless marked?(found)
      marked = settled(id) or return

      begin
        # marking may have renamed the project: its path as it is now
        api("DELETE", "projects/#{id}?permanently_remove=true&full_path=#{escape(marked.fetch('path_with_namespace'))}")
        settled(id, marked: false)
      rescue Error => e
        puts "#{name} is marked for deletion, GitLab removes it later (#{e.message})."
      end
    end

    def runs(name)
      all("#{project(name)}/pipelines?source=push").map do |pipeline|
        done = FINISHED.include?(pipeline.fetch("status"))
        problems = done && pipeline["status"] != "success" ? red_jobs(name, pipeline) : []
        Run.new(url: pipeline.fetch("web_url"), done: done, problems: problems, notes: [])
      end
    end

    def open_issue(repo, title)
      all("projects/#{escape(repo)}/issues?state=opened&in=title&search=#{escape(title)}")
        .find { |i| i["title"] == title }&.fetch("iid")
    end

    # GitLab creates the label in the project when it is missing.
    def create_issue(repo, title, body)
      issue = { "title" => title, "description" => body, "labels" => ISSUE_LABEL }
      api("POST", "projects/#{escape(repo)}/issues", issue).fetch("web_url")
    end

    def comment_issue(repo, number, body)
      api("POST", "projects/#{escape(repo)}/issues/#{number}/notes", { "body" => body })
      "#{repo}##{number}"
    end

    private

    def command
      host = ENV.fetch("GITLAB_HOST", "gitlab.com").sub(%r{\Ahttps?://}, "").chomp("/")
      [*super, "--hostname", host]
    end

    def escape(text) = ERB::Util.url_encode(text)

    def project(name) = "projects/#{escape("#{owner}/#{name}")}"

    def marked?(project) = !project["marked_for_deletion_on"].nil?

    # After a DELETE: nil once the project is gone, the project once it is marked for deletion
    # (unless marked is false: then only gone will do).
    def settled(id, marked: true)
      (DELETION / DELETION_POLL).times do
        project = api("GET", "projects/#{id}")
        return project if marked && marked?(project)

        sleep DELETION_POLL
      end
      raise Error, "still there #{DELETION} seconds after its deletion"
    rescue NotFound
      nil
    end

    # The problems of a pipeline that did not end in success.
    def red_jobs(name, pipeline)
      endpoint = "#{project(name)}/pipelines/#{pipeline.fetch('id')}"
      red = all("#{endpoint}/jobs").select { |job| RED.include?(job["status"]) && !job["allow_failure"] }
      if red.empty?
        why = api("GET", endpoint)["yaml_errors"]
        return ["the pipeline ended in #{pipeline['status']} with no red job#{": #{why}" if why}"]
      end

      red.map do |job|
        print_log(name, job["name"], "#{project(name)}/jobs/#{job.fetch('id')}/trace")
        "job #{job['name']}: #{job['status']}#{" (#{job['failure_reason']})" if job['failure_reason']}"
      end
    end
  end
end
