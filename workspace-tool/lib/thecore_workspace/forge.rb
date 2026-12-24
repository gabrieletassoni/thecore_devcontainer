# frozen_string_literal: true

require "open3"
require "uri"
require_relative "workspace"

module ThecoreWorkspace
  # The forges the tool creates repos on (spec #76, #91): where a new repo goes
  # (Target, resolved by Forge.resolve) and the adapter that creates and sets it
  # up there (Forge.adapter: Forge::GitHub through gh, Forge::GitLab through
  # `glab api`). Every repo the tool creates goes through Adapter#publish.
  module Forge
    KINDS = %w[github gitlab].freeze
    GITHUB_HOST = "github.com"

    # kind: "github" or "gitlab"; host: the forge's host name; owner: the
    # account, organisation or (sub)group path new repos go under.
    Target = Data.define(:kind, :host, :owner) do
      def to_s
        "#{kind} #{host}/#{owner}"
      end
    end

    module_function

    # Where a new repo goes, from the first source that names it:
    #   1. the flags: --forge github|gitlab and --owner <owner or group>, or
    #      --owner <the owner's or group's URL> (the forge then comes from the
    #      host: github.com is GitHub, any other host GitLab); a plain GitLab
    #      owner is on the Workspace's own GitLab host (2 or 3), else on
    #      $GITLAB_HOST, else gitlab.com;
    #   2. root's WORKSPACE.md, its Forge section's line `URL: <owner URL>`;
    #   3. root's origin remote (the umbrella's URL): its owner or group.
    # --forge alone, in a Workspace on that forge, means the Workspace's own
    # owner there (2 or 3). Returns nil when none names one (a local-only repo).
    def resolve(forge: nil, owner: nil, root: nil)
      own = owner ? nil : own_target(root)
      return from_flags(forge, owner, root) if owner || (forge && own&.kind != forge)

      own
    end

    def own_target(root)
      root && (from_workspace_md(root) || from_origin(root))
    end

    def adapter(target)
      { "github" => GitHub, "gitlab" => GitLab }.fetch(target.kind).new(target)
    end

    def from_flags(forge, owner, root)
      unless forge.nil? || KINDS.include?(forge)
        raise UsageError, "unknown forge '#{forge}': --forge takes #{KINDS.join(' or ')}"
      end
      raise UsageError, "--forge needs --owner <owner or group, or its URL>" if owner.to_s.empty?
      return from_url(owner, kind: forge) if url?(owner)
      raise UsageError, "--owner #{owner} needs --forge github|gitlab, or give the owner's URL" unless forge

      Target.new(kind: forge, host: default_host(forge, root), owner: owner.delete_prefix("/").delete_suffix("/"))
    end

    # The host of a plain owner: github.com; for GitLab the Workspace's own, when
    # it is on one, else $GITLAB_HOST (glab's own variable), else gitlab.com.
    def default_host(kind, root)
      return GITHUB_HOST if kind == "github"

      own = own_target(root)
      return own.host if own&.kind == kind

      ENV.fetch("GITLAB_HOST", "gitlab.com").sub(%r{\Ahttps?://}, "").chomp("/")
    end

    # The Forge section of WORKSPACE.md names the owner of new repos with a
    # line `URL: https://<host>/<owner or group>` (a list item or bold key too).
    def from_workspace_md(root)
      url = Workspace.declared_url(root, "Forge")
      url && from_url(url)
    end

    # An owner's or group's URL: its host and path (the forge from the host
    # unless kind is given).
    def from_url(url, kind: nil)
      host, path = parse_url(url)
      raise UsageError, "'#{url}' names no owner or group" if host.nil? || path.empty?

      Target.new(kind: kind || kind_for(host), host: host, owner: path)
    end

    def from_origin(root)
      out, _err, status = Open3.capture3("git", "-C", root, "remote", "get-url", "origin")
      url = out.strip
      return nil unless status.success? && !url.empty?

      host, path = parse_url(url)
      owner = File.dirname(path)
      return nil if host.nil? || owner == "."

      Target.new(kind: kind_for(host), host: host, owner: owner)
    end

    def url?(value)
      value.match?(%r{\Ahttps?://}i)
    end

    def kind_for(host)
      host == GITHUB_HOST ? "github" : "gitlab"
    end

    # [host, path] of an https, ssh:// or scp-like (git@host:path) URL, the
    # path without slashes around it or a .git suffix; [nil, nil] for others.
    def parse_url(url)
      if (m = url.match(%r{\A[\w.-]+@([\w.-]+):(?!/)(.+)\z}))
        host = m[1]
        path = m[2]
      else
        uri = URI.parse(url)
        host = uri.host
        path = uri.path
      end
      [host, path.to_s.sub(%r{\A/+}, "").sub(%r{/+\z}, "").delete_suffix(".git")]
    rescue URI::InvalidURIError
      [nil, nil]
    end
  end
end

require_relative "forge/adapter"
require_relative "forge/github"
require_relative "forge/gitlab"
