# frozen_string_literal: true

module ThecoreWorkspace
  module Forge
    # GitHub through `gh api` (REST): the repo under the authenticated user or an
    # organisation (the only owner for a GitHub App's token), repository rulesets for the branch and the tags, secret
    # scanning and push protection.
    class GitHub < Adapter
      # The stable release tags: X.Y.Z protected, X.Y.Z-rc.N left free.
      STABLE_TAGS = "[0-9]*.[0-9]*.[0-9]*"
      RC_TAGS = "*-rc.*"
      # Built-in repository role ids for ruleset bypass actors.
      MAINTAIN_ROLE = 2
      ADMIN_ROLE = 5
      MAINTAINERS = [MAINTAIN_ROLE, ADMIN_ROLE].map do |id|
        { "actor_id" => id, "actor_type" => "RepositoryRole", "bypass_mode" => "always" }
      end.freeze

      def cli
        "gh"
      end

      # GitHub names each required check: every job of the repo's CI.
      def required_checks(dir)
        CiChecks.of(dir)
      end

      def create(name, public:)
        check!(public: public) unless @repos
        repo = api("POST", @repos, { "name" => name, "private" => !public })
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

      # Logged in (else gh's own message says how to log in), the owner is the
      # gh user or an organisation, and its plan has rulesets for the repo.
      # gh may hold a GitHub App's installation token (the nightly acceptance's):
      # it is no user, so the owner can only be an organisation.
      def check_owner!(public:)
        user = login
        own = user&.fetch("login")&.casecmp?(target.owner)
        account = own ? user : organisation(user&.fetch("login"))
        check_plan!(account, own) unless public
        @repos = own ? "user/repos" : "orgs/#{target.owner}/repos"
      end

      # The gh user, nil for an App's token, which GitHub refuses "user".
      def login
        api("GET", "user")
      rescue Error => e
        raise unless e.message.include?("Resource not accessible by integration")
      end

      def organisation(login)
        api("GET", "orgs/#{target.owner}")
      rescue Error => e
        who = login ? "your account on #{target.host} (gh is logged in as #{login})" : "a user"
        raise Error, "'#{target.owner}' is neither #{who} nor an organisation " \
                     "#{login ? 'you' : "gh's token, a GitHub App's,"} can see: #{e.message}"
      end

      # The free plan refuses rulesets on private repos: without them the repo
      # would not meet the working rules.
      def check_plan!(account, own)
        plan = account.dig("plan", "name")
        return unless plan ? plan == "free" : rulesets_refused?(own)

        raise Error, "#{target.owner} is on GitHub's free plan, which cannot protect a branch of a private repo: use " \
                     "--public, a paid plan or a GitLab. Nothing was created"
      end

      # GitHub shows the plan only to some logins: when it does not, one of the
      # owner's private repos, if any, tells whether they can have rulesets.
      def rulesets_refused?(own)
        list = own ? "user/repos?affiliation=owner&visibility=private" : "orgs/#{target.owner}/repos?type=private"
        repo = (api("GET", "#{list}&per_page=1", allow_failure: true) || []).first
        return false unless repo

        api("GET", "repos/#{repo.fetch('full_name')}/rulesets")
        false
      rescue Error => e
        e.message.match?(/upgrade to/i)
      end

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
