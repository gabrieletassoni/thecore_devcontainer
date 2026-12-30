# frozen_string_literal: true

require "cgi"
require "io/console"
require "json"
require "net/http"
require "open3"
require "openssl"
require "securerandom"
require "socket"
require "time"
require "uri"

# The maintainer's one-time setup of spec #101 (#102): the organisation and GitHub App of the nightly
# forge acceptance, the RubyGems trusted publishers of the ATOMs, the extension's Open VSX and
# Marketplace registrations. A step already done is recognised and skipped; no secret is printed,
# logged or written to a file: the App's key goes from GitHub's answer straight to `gh secret set`,
# the RubyGems key is read without echo and only kept in memory.
module MaintainerSetup
  class Error < StandardError; end
  class UsageError < Error; end
  # Standard input ended: the maintainer stopped the run.
  class Stopped < Error; end

  OWNER = "gabrieletassoni"
  SECRETS_REPO = "#{OWNER}/thecore_devcontainer".freeze
  ORG = "thecore-acceptance"
  APP_NAME = "thecore-acceptance-nightly"
  APP_ID_SECRET = "ACCEPTANCE_APP_ID"
  APP_KEY_SECRET = "ACCEPTANCE_APP_PRIVATE_KEY"
  # The least the acceptance needs: create, configure (default branch, rulesets, secret scanning) and
  # delete repos, push code and workflows, read runs, jobs and logs. Metadata is always granted.
  APP_PERMISSIONS = { "actions" => "read", "administration" => "write", "contents" => "write",
                      "metadata" => "read", "workflows" => "write" }.freeze
  # The callers of the ATOM CI line (gabrieletassoni/thecore, atom-ci.yml) that publish to RubyGems:
  # each gem has the name of its repo.
  GEMS = %w[model_driven_api thecore_auth_commons thecore_backend_commons thecore_background_jobs
            thecore_dataentry_commons thecore_download_documents thecore_generators thecore_print_commons
            thecore_settings thecore_tcp_debug thecore_ui_commons thecore_ui_rails_admin].freeze
  PUBLISHER_TYPE = "OIDC::TrustedPublisher::GitHubAction"
  EXTENSION_REPO = "thecore_code_extension"
  EXTENSION_WORKFLOW = "main.yml"
  OPEN_VSX_PAGE = "https://open-vsx.org/user-settings/trusted-publishers"
  MARKETPLACE_PAGE = "https://marketplace.visualstudio.com/manage/publishers/#{OWNER}".freeze
  NEXT_COMMAND = "Next, in the same sitting: nightly-watcher's App command (its own guided setup, " \
                 "in the Workspace's private tracker)."

  # Where it talks to; the environment points it at stand-ins in test/maintainer-setup.sh.
  Config = Data.define(:github_api, :github_web, :rubygems, :browser, :state_file, :wait) do
    def self.from_env(env = ENV)
      state_home = env.fetch("XDG_STATE_HOME", File.join(Dir.home, ".local", "state"))
      new(github_api: env.fetch("MAINTAINER_SETUP_GITHUB_API", "https://api.github.com"),
          github_web: env.fetch("MAINTAINER_SETUP_GITHUB_WEB", "https://github.com"),
          rubygems: env.fetch("MAINTAINER_SETUP_RUBYGEMS", "https://rubygems.org"),
          browser: env["MAINTAINER_SETUP_BROWSER"] || env["BROWSER"],
          state_file: env.fetch("MAINTAINER_SETUP_STATE", File.join(state_home, "thecore", "maintainer-setup.json")),
          wait: Integer(env.fetch("MAINTAINER_SETUP_WAIT", "900")))
    end
  end

  def self.expected_publisher(gem)
    { "repository_owner" => OWNER, "repository_name" => gem, "workflow_filename" => "atom-ci.yml",
      "environment" => nil, "workflow_repository_owner" => OWNER, "workflow_repository_name" => "thecore" }
  end

  USAGE = <<~TEXT
    Usage: bin/maintainer-setup

    The one-time setup of spec #101, in one sitting: what only you can do in the web pages, with every
    value given, and the rest done here through the APIs. Each step is checked right after you do it;
    a step already done is recognised and skipped, so you can stop (Ctrl-C) and run it again.

      1. the free organisation #{ORG} (you create it: one form)
      2. the nightly acceptance's GitHub App, owned by #{ORG} and installable only there: one click to
         create it from a prefilled manifest, one to install it on all its repos. Its id and private key
         go straight into the Actions secrets #{APP_ID_SECRET} and #{APP_KEY_SECRET} of #{SECRETS_REPO};
         then a token is minted and the organisation's repos listed with it
      3. the RubyGems trusted publishers of the #{GEMS.size} ATOM gems, through RubyGems' API, with a key you
         create for it (scope "Configure trusted publishers" only, expiring tomorrow); each is read back
      4. the extension's trusted publisher on Open VSX (no API: you fill in the given values)
      5. the extension's trusted publishing policy on the Visual Studio Marketplace (no API either)

    Before: run it on the computer whose browser is signed in to GitHub (as #{OWNER}), RubyGems, Open VSX
    and the Marketplace, with Ruby and gh logged in as #{OWNER} (GH_TOKEN works too).
    No secret is printed or written to a file. Exit: 0 every step done, 1 stopped or refused, 2 usage.

    #{NEXT_COMMAND}
  TEXT

  class CLI
    def initialize(argv, config: Config.from_env, input: $stdin, output: $stdout)
      @argv = argv
      @config = config
      @input = input
      @output = output
    end

    def call
      return usage_error unless @argv.empty? || @argv == ["--help"] || @argv == ["-h"]
      return @output.puts(USAGE) || 0 unless @argv.empty?

      Setup.new(@config, UI.new(@input, @output, @config)).call
      0
    rescue Stopped => e
      @output.puts "\nStopped: #{e.message}. Every step done so far is kept: run it again to go on."
      1
    rescue Error => e
      @output.puts "\nmaintainer-setup: #{e.message}"
      1
    rescue Interrupt
      @output.puts "\nStopped. Every step done so far is kept: run it again to go on."
      1
    end

    private

    def usage_error
      warn "maintainer-setup: unknown arguments: #{@argv.join(' ')}\n\n#{USAGE}"
      2
    end
  end

  # What the maintainer sees and answers, one step at a time.
  class UI
    def initialize(input, output, config)
      @in = input
      @out = output
      @config = config
    end

    def stage(number, total, title)
      @out.puts "\n== Step #{number}/#{total}: #{title} =="
    end

    def say(text = "") = @out.puts(text)

    def done(text) = @out.puts("  done: #{text}")

    def open_url(url)
      @out.puts "  Opening #{url}"
      @out.puts "  (if no browser opens, open that address yourself)"
      browser = @config.browser || %w[xdg-open open wslview].find { |c| system("command -v #{c} > /dev/null 2>&1") }
      system(*browser.split, url, out: File::NULL, err: File::NULL) if browser
    end

    def wait_for_enter(text)
      @out.print "  #{text} Press Enter when done. "
      @out.flush
      @in.gets or raise Stopped, "no answer"
      @out.puts
    end

    # Read without echo when typed at a terminal; never printed.
    def ask_secret(text)
      loop do
        @out.print "  #{text}: "
        @out.flush
        value = @in.tty? ? @in.noecho(&:gets) : @in.gets
        @out.puts
        raise Stopped, "no answer" unless value

        value = value.strip
        return value unless value.empty?
      end
    end
  end

  # HTTP with JSON; Response#json is the parsed body, or nil when it is not JSON.
  Response = Data.define(:status, :body, :headers) do
    def ok? = status.between?(200, 299)

    def json
      JSON.parse(body)
    rescue JSON::ParserError, TypeError
      nil
    end

    # The message an API gives, never the whole body: an answer may carry a credential.
    def message
      data = json
      text = data.is_a?(Hash) ? (data["message"] || data["error"] || data["errors"]&.to_json) : body.to_s[0, 300]
      "HTTP #{status}: #{text.to_s.strip}"
    end
  end

  module HTTP
    def self.request(method, url, headers: {}, body: nil)
      uri = URI(url)
      req = Net::HTTP.const_get(method.capitalize).new(uri)
      headers.each { |k, v| req[k] = v }
      if body
        req["Content-Type"] = "application/json"
        req.body = JSON.generate(body)
      end
      res = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", open_timeout: 30, read_timeout: 60) do |h|
        h.request(req)
      end
      Response.new(status: res.code.to_i, body: res.body.to_s, headers: res.to_hash)
    rescue SocketError, SystemCallError, IOError, Net::OpenTimeout, Net::ReadTimeout, Net::HTTPBadResponse,
           OpenSSL::SSL::SSLError => e
      raise Error, "cannot reach #{uri.host}: #{e.class}"
    end
  end

  # GitHub's REST API with the maintainer's gh login, or a given token.
  class GitHub
    def initialize(base, token)
      @base = base
      @token = token
    end

    def call(method, path, body = nil, token: @token)
      headers = { "Accept" => "application/vnd.github+json", "X-GitHub-Api-Version" => "2022-11-28" }
      headers["Authorization"] = "Bearer #{token}" if token
      HTTP.request(method, "#{@base}#{path}", headers: headers, body: body)
    end

    def get!(path)
      res = call("GET", path)
      raise Error, "GitHub refused GET #{path}: #{res.message}" unless res.ok?

      res.json
    end
  end

  # A GitHub App's JWT (RS256, ten minutes at most, issued by the App's id).
  module AppJWT
    def self.for(app_id, pem)
      now = Time.now.to_i
      head = b64url(JSON.generate({ "alg" => "RS256", "typ" => "JWT" }))
      body = b64url(JSON.generate({ "iat" => now - 60, "exp" => now + 540, "iss" => app_id.to_s }))
      sig = OpenSSL::PKey::RSA.new(pem).sign("SHA256", "#{head}.#{body}")
      "#{head}.#{body}.#{b64url(sig)}"
    end

    def self.b64url(data) = [data].pack("m0").tr("+/", "-_").delete("=")
  end

  # Progress that GitHub or RubyGems cannot tell again without a credential, or at all: the steps
  # you confirm by hand and the time the gems were read back. Never a secret.
  class Progress
    def initialize(file)
      @file = file
      @data = File.exist?(file) ? JSON.parse(File.read(file)) : {}
    end

    def [](key) = @data[key]

    def []=(key, value)
      @data[key] = value
      FileUtils.mkdir_p(File.dirname(@file))
      File.write(@file, JSON.pretty_generate(@data))
    end
  end

  class Setup
    TOTAL = 5

    def initialize(config, ui)
      @config = config
      @ui = ui
      require "fileutils"
      @progress = Progress.new(config.state_file)
    end

    def call
      @github = GitHub.new(@config.github_api, gh_token)
      check_login!
      organisation
      app
      gems
      open_vsx
      marketplace
      @ui.say "\nEvery step is done."
      @ui.say NEXT_COMMAND
    end

    private

    def gh_token
      token, status = Open3.capture2("gh", "auth", "token", "--hostname", "github.com", err: File::NULL)
      raise Error, "gh is not logged in to github.com: run `gh auth login`, then run this again" unless status.success?

      token.strip
    rescue Errno::ENOENT
      raise Error, "gh is not installed: install the GitHub CLI and run `gh auth login`"
    end

    def check_login!
      login = @github.get!("/user")["login"]
      return if login == OWNER

      raise Error, "gh is logged in as #{login}, not #{OWNER}: run `gh auth switch -u #{OWNER}`, or prefix the " \
                   "command with GH_TOKEN=$(gh auth token -h github.com -u #{OWNER})"
    end

    # 1. The organisation: no API creates one, so the maintainer does, and GitHub tells when it is there.
    def organisation
      @ui.stage(1, TOTAL, "the organisation #{ORG}")
      return @ui.done("#{ORG} exists and you are its owner") if org_owner?
      if @github.call("GET", "/orgs/#{ORG}").ok?
        raise Error, "#{ORG} exists but you are not its owner: it must be yours, ask its owner or pick it back"
      end

      @ui.open_url("#{@config.github_web}/account/organizations/new?plan=free")
      @ui.say "  Choose the Free plan and fill in:"
      @ui.say "    Organization name:  #{ORG}"
      @ui.say "    Contact email:      your email"
      @ui.say "    This organization belongs to: My personal account"
      until org_owner?
        @ui.wait_for_enter("Create it.")
        @ui.say "  #{ORG} is not there yet, or you are not its owner: check the page." unless org_owner?
      end
      @ui.done("#{ORG} exists and you are its owner")
    end

    def org_owner?
      res = @github.call("GET", "/user/memberships/orgs/#{ORG}")
      res.ok? && res.json["role"] == "admin" && res.json["state"] == "active"
    end

    # 2. The App: created from a manifest, its key stored at once, installed, then proved with a token.
    def app
      @ui.stage(2, TOTAL, "the nightly acceptance's GitHub App")
      stored = secret_names.include?(APP_ID_SECRET) && secret_names.include?(APP_KEY_SECRET)
      if stored
        @ui.done("the App exists, its id and key are in #{SECRETS_REPO}'s secrets")
        created = nil
      else
        created = create_app
      end
      installation = install(created ? created["slug"] : (@progress["app_slug"] || APP_NAME))
      return token_check(created, installation) if created

      @ui.say "  The token check needs the App's key, which is only in the secrets now: it cannot be read back " \
              "here. Every nightly forge acceptance proves it."
    end

    def secret_names
      @secret_names ||= @github.get!("/repos/#{SECRETS_REPO}/actions/secrets")["secrets"].map { |s| s["name"] }
    end

    def create_app
      if @github.call("GET", "/apps/#{APP_NAME}").ok?
        raise Error, "the App #{APP_NAME} exists but its key was not stored: #{delete_app(APP_NAME)}"
      end

      @ui.say "  Your browser shows GitHub's page to create the App, already filled in: click " \
              "\"Create GitHub App for #{ORG}\". Then come back here."
      code = ManifestFlow.new(@config, @ui).code(manifest_for: ->(redirect) { manifest(redirect) })
      res = @github.call("POST", "/app-manifests/#{code}/conversions", token: nil)
      raise Error, "GitHub refused to hand over the new App: #{res.message}" unless res.ok?

      app = res.json
      store_app(app)
      app
    end

    def delete_app(slug)
      "delete it at #{@config.github_web}/organizations/#{ORG}/settings/apps/#{slug}/advanced, then run this again"
    end

    def manifest(redirect)
      { "name" => APP_NAME, "url" => "https://github.com/#{SECRETS_REPO}",
        "description" => "Nightly forge acceptance of #{SECRETS_REPO}: creates and deletes throwaway repos of #{ORG}.",
        "hook_attributes" => { "url" => "https://github.com/#{SECRETS_REPO}", "active" => false },
        "redirect_url" => redirect, "public" => false,
        "default_permissions" => APP_PERMISSIONS, "default_events" => [] }
    end

    # Checked before anything is stored: with the secrets there, a later run would take the App for done.
    def store_app(app)
      owner = app.dig("owner", "login")
      raise Error, "the App was created under #{owner}, not #{ORG}: delete it and run this again" unless owner == ORG
      unless app["permissions"].nil? || app["permissions"] == APP_PERMISSIONS
        raise Error, "the App's permissions are #{app['permissions'].to_json}, not #{APP_PERMISSIONS.to_json}: " \
                     "#{delete_app(app.fetch('slug'))}"
      end

      set_secret(APP_ID_SECRET, app.fetch("id").to_s)
      set_secret(APP_KEY_SECRET, app.fetch("pem"))
      @progress["app_slug"] = app.fetch("slug")
      @progress["app_id"] = app.fetch("id")
      @ui.done("App #{app['slug']} (id #{app['id']}) created; id and private key stored as secrets " \
               "#{APP_ID_SECRET} and #{APP_KEY_SECRET} of #{SECRETS_REPO}")
    end

    # The value goes from memory to gh's standard input: never an argument, a file or the output.
    def set_secret(name, value)
      _out, err, status = Open3.capture3("gh", "secret", "set", name, "--repo", SECRETS_REPO, stdin_data: value)
      raise Error, "gh could not store the secret #{name}: #{err.lines.last.to_s.strip}" unless status.success?
    end

    def install(slug)
      installation = find_installation(slug)
      unless installation
        @ui.open_url("#{@config.github_web}/apps/#{slug}/installations/new")
        @ui.say "  Install it on #{ORG}, with \"All repositories\"."
        until (installation = find_installation(slug))
          @ui.wait_for_enter("Install it.")
          @ui.say "  It is not installed on #{ORG} yet: check the page." unless find_installation(slug)
        end
      end
      check_installation!(installation)
      @ui.done("installed on #{ORG}, all repositories")
      installation
    end

    def find_installation(slug)
      @github.get!("/orgs/#{ORG}/installations")["installations"].find { |i| i["app_slug"] == slug }
    end

    def check_installation!(installation)
      return if installation["repository_selection"] == "all"

      raise Error, "the App is installed on selected repositories only: choose \"All repositories\" at " \
                   "#{@config.github_web}/organizations/#{ORG}/settings/installations/#{installation['id']}, " \
                   "then run this again"
    end

    def token_check(app, installation)
      jwt = AppJWT.for(app.fetch("id"), app.fetch("pem"))
      res = @github.call("POST", "/app/installations/#{installation['id']}/access_tokens", token: jwt)
      raise Error, "GitHub refused the App a token: #{res.message}" unless res.ok?

      token = res.json.fetch("token")
      list = @github.call("GET", "/installation/repositories?per_page=100", token: token)
      raise Error, "the App's token cannot list #{ORG}'s repos: #{list.message}" unless list.ok?

      names = list.json["repositories"].map { |r| r["full_name"] }
      @github.call("DELETE", "/installation/token", token: token)
      @ui.done("a token minted for the App lists #{names.size} repo(s) of #{ORG}" +
               (names.empty? ? "" : ": #{names.join(', ')}"))
    end

    # 3. The gems: one trusted publisher each, the ATOM's repo calling the line's atom-ci.yml.
    def gems
      @ui.stage(3, TOTAL, "RubyGems trusted publishers of the #{GEMS.size} ATOM gems")
      if @progress["gems_verified_at"]
        return @ui.done("registered and read back on #{@progress['gems_verified_at']}")
      end

      @ui.open_url("#{@config.rubygems}/profile/api_keys/new")
      @ui.say "  Create a new API key:"
      @ui.say "    Name:        thecore trusted publishers #{Time.now.strftime('%Y-%m-%d')}"
      @ui.say "    Scopes:      Configure trusted publishers (only this one)"
      @ui.say "    Gem scope:   all gems"
      @ui.say "    Expiration:  tomorrow"
      @ui.say "  Copy the key; paste it here (it is not shown, and kept only in memory)."
      rubygems = RubyGems.new(@config.rubygems, @ui.ask_secret("RubyGems API key"), @ui)
      GEMS.each { |gem| register(rubygems, gem) }
      verify(rubygems)
      @progress["gems_verified_at"] = Time.now.utc.iso8601
      @ui.say "  The key expires by itself tomorrow; you may also delete it now at #{@config.rubygems}/profile/api_keys."
    end

    def register(rubygems, gem)
      return @ui.done("#{gem}: already registered") if matching?(rubygems.publishers(gem), gem)

      rubygems.create(gem, MaintainerSetup.expected_publisher(gem))
      @ui.done("#{gem}: registered")
    end

    def matching?(list, gem)
      want = MaintainerSetup.expected_publisher(gem)
      list.any? do |p|
        p["trusted_publisher_type"] == PUBLISHER_TYPE &&
          want.all? { |k, v| p.fetch("trusted_publisher", {})[k].to_s == v.to_s }
      end
    end

    def verify(rubygems)
      wrong = GEMS.reject { |gem| matching?(rubygems.publishers(gem), gem) }
      raise Error, "read back from RubyGems, these gems lack the expected publisher: #{wrong.join(', ')}" if wrong.any?

      @ui.done("read back: all #{GEMS.size} gems have the publisher #{OWNER}/<gem>, workflow " \
               "#{OWNER}/thecore atom-ci.yml, no environment")
    end

    # 4. Open VSX: no API, so the maintainer registers it with the values given.
    def open_vsx
      by_hand(4, "Open VSX trusted publisher of the extension", "open_vsx_confirmed_at", OPEN_VSX_PAGE,
              ["Choose the namespace #{OWNER}, then the extension thecore, and add a GitHub Actions publisher:",
               "  Organization or User name:  #{OWNER}",
               "  Repository name:            #{EXTENSION_REPO}",
               "  Workflow filename:          #{EXTENSION_WORKFLOW}",
               "  Environment name:           (leave empty)"])
    end

    # 5. The Marketplace: no API either.
    def marketplace
      by_hand(5, "Visual Studio Marketplace trusted publishing policy", "marketplace_confirmed_at", MARKETPLACE_PAGE,
              ["Open the publisher #{OWNER}, tab \"Trusted Publishing\", expand \"Create\" and fill in:",
               "  Policy name:              Release workflow",
               "  Repository owner:         #{OWNER}",
               "  Repository:               #{EXTENSION_REPO}",
               "  Workflow:                 #{EXTENSION_WORKFLOW}",
               "  Environment (optional):   (leave empty)",
               "then select \"Create\"."])
    end

    def by_hand(number, title, key, url, lines)
      @ui.stage(number, TOTAL, title)
      if @progress[key]
        @ui.done("confirmed by you on #{@progress[key]}")
      else
        @ui.open_url(url)
        lines.each { |l| @ui.say "  #{l}" }
        @ui.wait_for_enter("Create it.")
        @progress[key] = Time.now.utc.iso8601
        @ui.done("confirmed by you")
      end
      @ui.say "  It cannot be read back: no API shows it; the extension's next release proves it."
    end
  end

  # RubyGems' trusted publisher API with a key scoped to "Configure trusted publishers".
  class RubyGems
    def initialize(base, key, ui)
      @base = base
      @key = key
      @ui = ui
      @otp = nil
    end

    def publishers(gem)
      res = call("GET", gem)
      res.json || []
    end

    def create(gem, publisher)
      call("POST", gem, { "trusted_publisher_type" => PUBLISHER_TYPE,
                          "trusted_publisher" => publisher.reject { |_, v| v.nil? } })
    end

    private

    def call(method, gem, body = nil)
      3.times do
        headers = { "Authorization" => @key, "Accept" => "application/json" }
        headers["OTP"] = @otp if @otp
        res = HTTP.request(method, "#{@base}/api/v1/gems/#{gem}/trusted_publishers", headers: headers, body: body)
        return res if res.ok?
        raise refused(gem, res) unless res.status == 401 && res.body.match?(/OTP|multifactor/i)

        @otp = @ui.ask_secret("RubyGems asks for your one-time code (MFA)")
      end
      raise Error, "RubyGems refused the one-time code three times"
    end

    def refused(gem, res)
      Error.new("RubyGems refused the key for #{gem}: #{res.message}. The key needs the scope \"Configure " \
                "trusted publishers\", all gems, and you must own #{gem}: create another and run this again")
    end
  end

  # GitHub's App manifest flow: a page on this computer posts the manifest to GitHub; GitHub sends the
  # browser back here with a one-time code, exchanged for the App's id and key.
  class ManifestFlow
    def initialize(config, ui)
      @config = config
      @ui = ui
    end

    def code(manifest_for:)
      server = TCPServer.new("127.0.0.1", 0)
      base = "http://127.0.0.1:#{server.addr[1]}"
      state = SecureRandom.hex(16)
      page = form_page(manifest_for.call("#{base}/created"), state)
      codes = Queue.new
      thread = Thread.new { serve(server, page, state, codes) }
      @ui.open_url("#{base}/")
      code = codes.pop(timeout: @config.wait)
      raise Error, "GitHub did not send the browser back within #{@config.wait / 60} minutes: run this again" unless code

      code
    ensure
      thread&.kill
      server&.close
    end

    private

    def form_page(manifest, state)
      action = CGI.escapeHTML("#{@config.github_web}/organizations/#{ORG}/settings/apps/new?state=#{state}")
      <<~HTML
        <!DOCTYPE html>
        <html><head><meta charset="utf-8"><title>Create the App</title></head>
        <body onload="document.forms[0].submit()">
        <form method="post" action="#{action}">
        <input type="hidden" name="manifest" value="#{CGI.escapeHTML(JSON.generate(manifest))}">
        <p>Sending the App's manifest to GitHub... <button type="submit">Continue</button></p>
        </form></body></html>
      HTML
    end

    def serve(server, page, state, codes)
      loop do
        sock = server.accept
        line = sock.gets.to_s
        nil while (h = sock.gets) && h != "\r\n"
        uri = URI(line.split[1].to_s)
        query = URI.decode_www_form(uri.query.to_s).to_h
        if uri.path == "/"
          reply(sock, 200, "text/html", page)
        elsif uri.path == "/created" && query["state"] == state && query["code"]
          reply(sock, 200, "text/plain", "The App is created: go back to the terminal.")
          codes << query["code"]
        else
          reply(sock, 404, "text/plain", "Not found")
        end
      rescue StandardError
        nil
      ensure
        sock&.close
      end
    end

    def reply(sock, status, type, body)
      sock.write("HTTP/1.1 #{status} #{status == 200 ? 'OK' : 'Not Found'}\r\nContent-Type: #{type}; charset=utf-8\r\n" \
                 "Content-Length: #{body.bytesize}\r\nConnection: close\r\n\r\n#{body}")
    end
  end
end
