# frozen_string_literal: true

module ThecoreWorkspace
  # Where a new ATOM's gem is published (#92): rubygems.org for a public one,
  # else the private gem server WORKSPACE.md declares. Never rubygems.org by
  # default: a private ATOM must not end up there because nobody named a server.
  module GemServer
    RUBYGEMS = "rubygems.org"

    module_function

    # The host of the `URL:` line in WORKSPACE.md's Gem servers section.
    def private_host(root)
      url = Workspace.declared_url(root, "Gem servers")
      raise UsageError, <<~MESSAGE.tr("\n", " ").strip unless url
        where is the gem published? Give --public for a public ATOM on rubygems.org, or name the private gem
        server in WORKSPACE.md's Gem servers section, a line `URL: https://<gem server>`
      MESSAGE

      url[%r{\Ahttps://([^/]+)/?\z}i, 1] ||
        raise(Error, "WORKSPACE.md's gem server '#{url}' must be https://<host>, with no path")
    end
  end
end
