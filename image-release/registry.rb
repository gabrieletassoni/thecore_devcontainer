# frozen_string_literal: true

require "digest"
require "json"
require "net/http"
require "time"
require "uri"

module ImageRelease
  class Error < StandardError; end
  class UsageError < Error; end
  class NotFound < Error; end

  # A manifest exactly as the registry holds it: tagging those bytes again keeps the digest.
  Manifest = Data.define(:digest, :type, :body)
  Tag = Data.define(:name, :updated_at)

  # Docker Hub: the registry API for manifests and tags, Hub's own API to list and delete tags (the
  # registry's deletes manifests, not tags). With no DOCKERHUB_TOKEN it only reads, as anyone does.
  # IMAGE_RELEASE_HOST, one address in place of all three hosts, is for test/image-release.sh.
  class Registry
    ACCEPT = %w[application/vnd.oci.image.index.v1+json application/vnd.docker.distribution.manifest.list.v2+json
                application/vnd.oci.image.manifest.v1+json application/vnd.docker.distribution.manifest.v2+json].join(", ")
    REDIRECTS = %w[301 302 303 307 308].freeze
    TRIES = 3

    def initialize(user, env: ENV)
      @user = user
      @login = env.values_at("DOCKERHUB_USERNAME", "DOCKERHUB_TOKEN").map(&:to_s)
      host = env["IMAGE_RELEASE_HOST"].to_s
      @registry, @auth, @hub =
        host.empty? ? %w[https://registry-1.docker.io https://auth.docker.io https://hub.docker.com] : [host] * 3
      @tokens = {}
    end

    # The manifest a tag or a digest names; nil when there is none.
    def manifest(image, ref)
      response = request("GET", "#{@registry}/v2/#{@user}/#{image}/manifests/#{ref}", "Accept" => ACCEPT, **bearer(image))
      return nil if response.code == "404"

      body = success(response, "#{image}:#{ref}").body
      digest = "sha256:#{Digest::SHA256.hexdigest(body)}"
      raise Error, "#{image}@#{ref}: the registry answered #{digest}" if ref.start_with?("sha256:") && ref != digest

      Manifest.new(digest: digest, type: response["content-type"], body: body)
    end

    # When the image was built: its config's date, which no tagging changes.
    def created(image, manifest)
      doc = JSON.parse(manifest.body)
      if doc["manifests"]
        entry = doc["manifests"].find { |m| m.dig("platform", "os") == "linux" }
        entry or raise Error, "#{image}@#{manifest.digest} holds no linux image"
        doc = JSON.parse(manifest(image, entry.fetch("digest")).body)
      end
      config = request("GET", "#{@registry}/v2/#{@user}/#{image}/blobs/#{doc.dig('config', 'digest')}", **bearer(image))
      Time.parse(JSON.parse(success(config, "#{image}'s config").body).fetch("created"))
    end

    def tag(image, manifest, name)
      response = request("PUT", "#{@registry}/v2/#{@user}/#{image}/manifests/#{name}", manifest.body,
                         "Content-Type" => manifest.type, **bearer(image))
      success(response, "tagging #{image}:#{name}")
    end

    def tags(image)
      url = "#{@hub}/v2/repositories/#{@user}/#{image}/tags?page_size=100"
      found = []
      while url
        page = JSON.parse(success(request("GET", url), "#{image}'s tags").body)
        found.concat(page.fetch("results").map { |t| Tag.new(name: t["name"], updated_at: Time.parse(t["last_updated"])) })
        url = page["next"]
      end
      found
    end

    def delete_tag(image, name)
      response = request("DELETE", "#{@hub}/v2/repositories/#{@user}/#{image}/tags/#{name}/",
                         "Authorization" => "Bearer #{hub_token}")
      success(response, "deleting #{image}:#{name}") unless response.code == "404"
    end

    private

    def writer? = @login.none?(&:empty?)

    def bearer(image)
      @tokens[image] ||= begin
        scope = "repository:#{@user}/#{image}:#{writer? ? 'pull,push' : 'pull'}"
        url = "#{@auth}/token?#{URI.encode_www_form(service: 'registry.docker.io', scope: scope)}"
        headers = writer? ? { "Authorization" => "Basic #{[@login.join(':')].pack('m0')}" } : {}
        JSON.parse(success(request("GET", url, **headers), "the registry's token for #{image}").body).fetch("token")
      end
      { "Authorization" => "Bearer #{@tokens[image]}" }
    end

    def hub_token
      @hub_token ||= begin
        login = JSON.generate(identifier: @login[0], secret: @login[1])
        response = request("POST", "#{@hub}/v2/auth/token", login, "Content-Type" => "application/json")
        JSON.parse(success(response, "Docker Hub's login").body).fetch("access_token")
      end
    end

    def success(response, what)
      return response if response.code.start_with?("2")

      raise Error, "#{what}: HTTP #{response.code}"
    end

    # Every call can be repeated safely: a network failure or a 5xx is tried again. A redirect (a blob's
    # storage) is followed without this registry's token, which that host refuses.
    def request(method, url, body = nil, **headers)
      uri = URI(url)
      attempt = 0
      begin
        attempt += 1
        call = Net::HTTP.const_get(method.capitalize).new(uri, headers)
        call.body = body if body
        response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", open_timeout: 15,
                                                       read_timeout: 60) { |http| http.request(call) }
        raise IOError, "HTTP #{response.code}" if response.code.start_with?("5") && attempt < TRIES
      rescue SystemCallError, SocketError, IOError, Timeout::Error, OpenSSL::SSL::SSLError => e
        raise Error, "#{method} #{uri.host}: #{e.message}" if attempt >= TRIES

        sleep(attempt * retry_wait)
        retry
      end
      return response unless REDIRECTS.include?(response.code) && response["location"]

      request("GET", URI.join(url, response["location"]).to_s)
    end

    def retry_wait = @registry.start_with?("https") ? 5 : 0
  end
end
