# frozen_string_literal: true

require "erb"

module ThecoreWorkspace
  module Forge
    # GitLab through `glab api` (REST v4) on the target's host: the project in a
    # group or user namespace, its protected branch and tags, and the merge rule.
    # Secret Detection comes from the ATOM CI line, not from here.
    class GitLab < Adapter
      MAINTAINER = 40
      NO_ONE = 0
      # GitLab's protected tag names know only the `*` wildcard, so the stable
      # pattern cannot leave X.Y.Z-rc.N out: every X.Y.Z-shaped tag, rc ones
      # included, is created by Maintainers only.
      STABLE_TAGS = "*.*.*"

      def cli
        "glab"
      end

      # GitLab requires the pipeline as a whole, not its jobs by name.
      def required_checks(_dir)
        ["pipeline"]
      end

      def create(name, public:)
        check!(public: public) unless @namespace_id
        project = api("POST", "projects", { "name" => name, "path" => name, "namespace_id" => @namespace_id,
                                            "visibility" => public ? "public" : "private" })
        @id = project.fetch("id")
        { clone_url: project.fetch("http_url_to_repo"), web_url: project.fetch("web_url") }
      end

      def make_default(branch)
        api("PUT", "projects/#{@id}", { "default_branch" => branch })
      end

      # Seconds waited before each new try at replacing the default protection.
      PROTECT_RETRY_DELAYS = [1, 2, 4].freeze
      # GitLab's answers to a protection of a branch already protected: the
      # conflict (409), or its uniqueness validation (422, which glab prints
      # without the status). Any other refusal is raised at once.
      ALREADY_PROTECTED = /\(HTTP 409\)|\{"message":\["Name has already been taken"\]\}/

      # GitLab protects the first pushed branch with the instance's defaults:
      # that protection is replaced by the working rules' one. GitLab applies it
      # asynchronously after the push, so it may land after the DELETE, and the
      # POST is then refused as ALREADY_PROTECTED: delete it again and retry, a
      # few times (#113).
      def protect_branch(branch, checks:, direct_push:)
        unless checks.empty?
          api("PUT", "projects/#{@id}", { "only_allow_merge_if_pipeline_succeeds" => true,
                                          "allow_merge_on_skipped_pipeline" => false })
        end
        body = { "name" => branch, "push_access_level" => direct_push ? MAINTAINER : NO_ONE,
                 "merge_access_level" => MAINTAINER, "allow_force_push" => false }
        delays = PROTECT_RETRY_DELAYS.dup
        begin
          api("DELETE", "projects/#{@id}/protected_branches/#{escape(branch)}", allow_failure: true)
          api("POST", "projects/#{@id}/protected_branches", body)
        rescue Error => e
          raise unless e.message.match?(ALREADY_PROTECTED) && (delay = delays.shift)

          sleep delay
          retry
        end
      end

      def protect_stable_tags
        api("POST", "projects/#{@id}/protected_tags", { "name" => STABLE_TAGS, "create_access_level" => MAINTAINER })
      end

      private

      # Logged in to the host and the owner's namespace exists.
      def check_owner!(**)
        @namespace_id = api("GET", "namespaces/#{escape(target.owner)}").fetch("id")
      rescue Error => e
        raise Error, "no group or user '#{target.owner}' on #{target.host} that glab can see (is glab logged in " \
                     "there? `glab auth login --hostname #{target.host}`): #{e.message}"
      end

      def escape(path)
        ERB::Util.url_encode(path)
      end
    end
  end
end
