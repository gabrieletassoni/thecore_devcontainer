# frozen_string_literal: true

module ThecoreWorkspace
  module Forge
    # GitHub through `gh api` (REST): the repo under the authenticated user or an
    # organisation, repository rulesets for the branch and the tags, secret
    # scanning and push protection.
    class GitHub < Adapter
      # Built-in repository role ids for ruleset bypass actors.
      MAINTAIN_ROLE = 2
      ADMIN_ROLE = 5
      MAINTAINERS = [MAINTAIN_ROLE, ADMIN_ROLE].map do |id|
        { "actor_id" => id, "actor_type" => "RepositoryRole", "bypass_mode" => "always" }
      end.freeze

      def cli
        "gh"
      end

      # Logged in (else gh's own message says how to log in).
      def check!
        @login = api("GET", "user").fetch("login")
      end

      def create(name, public:)
        check! unless @login
        endpoint = @login.casecmp?(target.owner) ? "user/repos" : "orgs/#{target.owner}/repos"
        repo = api("POST", endpoint, { "name" => name, "private" => !public })
        @full_name = repo.fetch("full_name")
        { clone_url: repo.fetch("clone_url"), web_url: repo.fetch("html_url") }
      end

      def make_default(branch)
        api("PATCH", "repos/#{@full_name}", { "default_branch" => branch })
      end

      # Two rulesets: the history one binds everybody (no force push, no
      # deletion); the pull request one lets Maintainers and admins bypass it
      # when direct_push (the umbrella, whose pointers `sync` pushes).
      def protect_branch(branch, checks:, direct_push:)
        ref = "refs/heads/#{branch}"
        ruleset("#{branch}: history", "branch", [ref], [], %w[deletion non_fast_forward])
        rules = [{ "type" => "pull_request", "parameters" => pull_request_parameters }]
        unless checks.empty?
          rules << { "type" => "required_status_checks",
                     "parameters" => { "strict_required_status_checks_policy" => false,
                                       "required_status_checks" => checks.map { |c| { "context" => c } } } }
        end
        ruleset("#{branch}: pull requests", "branch", [ref], [], rules, bypass: direct_push ? MAINTAINERS : [])
      end

      # Stable tags are never moved or deleted, and only Maintainers and admins
      # create them; rc tags match no ruleset.
      def protect_stable_tags
        refs = ["refs/tags/#{STABLE_TAGS}"]
        free = ["refs/tags/#{RC_TAGS}"]
        ruleset("stable tags", "tag", refs, free, %w[update deletion non_fast_forward])
        ruleset("stable tags: created by Maintainers", "tag", refs, free, %w[creation], bypass: MAINTAINERS)
      end

      # GitHub refuses both on a private repo of an account without GitHub
      # Secret Protection: then a warning, not a failure, says so.
      def enable_secret_scanning(public:)
        body = { "security_and_analysis" => { "secret_scanning" => { "status" => "enabled" },
                                              "secret_scanning_push_protection" => { "status" => "enabled" } } }
        return if api("PATCH", "repos/#{@full_name}", body, allow_failure: !public)

        warn "thecore-workspace: warning: GitHub did not turn on secret scanning and push protection for the " \
             "private repo #{@full_name} (it needs GitHub Secret Protection): turn them on in its settings when " \
             "the account has it"
      end

      private

      def pull_request_parameters
        { "required_approving_review_count" => 0, "dismiss_stale_reviews_on_push" => false,
          "require_code_owner_review" => false, "require_last_push_approval" => false,
          "required_review_thread_resolution" => false }
      end

      def ruleset(name, target_kind, include, exclude, rules, bypass: [])
        rules = rules.map { |r| r.is_a?(String) ? { "type" => r } : r }
        api("POST", "repos/#{@full_name}/rulesets",
            { "name" => name, "target" => target_kind, "enforcement" => "active", "bypass_actors" => bypass,
              "conditions" => { "ref_name" => { "include" => include, "exclude" => exclude } }, "rules" => rules })
      end
    end
  end
end
