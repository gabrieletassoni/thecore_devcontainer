# frozen_string_literal: true

require "json"
require "net/http"
require "uri"

module ThecoreWorkspace
  # The published dev image, gabrieletassoni/vscode-devcontainers-thecore, whose
  # version tags (MAJOR.YEAR.MONTH.DAY) are thecore_devcontainer's versions.
  # THECORE_WORKSPACE_DEV_IMAGE names another repository and
  # THECORE_WORKSPACE_TAGS_URL another tag list (a URL, or a file with the same
  # JSON): test/workspace-tool.sh points them at locally built images.
  module DevImage
    REPOSITORY = "gabrieletassoni/vscode-devcontainers-thecore"
    VERSION = /\A\d+(\.\d+){2,3}\z/

    module_function

    def repository
      Git.present(ENV.fetch("THECORE_WORKSPACE_DEV_IMAGE", nil)) || REPOSITORY
    end

    def reference(version)
      "#{repository}:#{version}"
    end

    # Whether version is one the registry can have: not a checkout's or a local
    # build's (3.0.0.0-local).
    def version?(version)
      VERSION.match?(version)
    end

    # Pins the rendered devcontainer to that exact version: the Dockerfile's
    # FROM default and the image compose passes to it both name the major's
    # floating tag until then.
    def pin!(root, version, major)
      floating = /#{Regexp.escape(REPOSITORY)}:#{major}\b/
      %w[.devcontainer/Dockerfile .devcontainer/docker-compose.yml].each do |rel|
        file = File.join(root, rel)
        text = File.read(file)
        raise Error, "#{rel} names no #{REPOSITORY}:#{major} to pin" unless text.match?(floating)

        File.write(file, text.gsub(floating, reference(version)))
      end
    end

    # The newest published version of the major: the highest numeric tag
    # starting with "<major>." (floating tags such as 3 and latest are not
    # versions).
    def latest(major)
      versions = tags.select { |t| version?(t) && t.split(".").first.to_i == major }
      raise Error, "no published version of Thecore #{major} in #{repository}'s tags" if versions.empty?

      versions.max_by { |v| v.split(".").map(&:to_i) }
    end

    # Every tag of the repository, following the registry API's pages.
    def tags
      url = Git.present(ENV.fetch("THECORE_WORKSPACE_TAGS_URL", nil)) ||
            "https://hub.docker.com/v2/repositories/#{repository}/tags?page_size=100"
      names = []
      while url
        page = JSON.parse(fetch(url))
        names.concat(page.fetch("results").map { |r| r.fetch("name") })
        url = page["next"]
      end
      names
    rescue JSON::ParserError, KeyError => e
      raise Error, "unreadable tag list of #{repository}: #{e.message}"
    end

    def fetch(url)
      return File.read(url) unless url.match?(%r{\Ahttps?://})

      response = Net::HTTP.get_response(URI(url))
      return response.body if response.is_a?(Net::HTTPSuccess)

      raise Error, "cannot list #{repository}'s tags (#{url}: HTTP #{response.code}); pass --to VERSION"
    rescue SystemCallError, SocketError, Timeout::Error => e
      raise Error, "cannot list #{repository}'s tags (#{url}): #{e.message}; pass --to VERSION"
    end
  end
end
