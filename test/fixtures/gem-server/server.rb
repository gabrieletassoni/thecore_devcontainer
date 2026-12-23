# frozen_string_literal: true

# rubygems.org with one more gem, for test/workspace-tool.sh: a generated app's Gemfile names
# thecore_generators, whose version under test may not be published yet. Bundler is pointed here
# with a mirror of https://rubygems.org; this answers the compact index entry and the download of
# the local gem, and redirects everything else to rubygems.org. Standard library only.
# Usage: ruby server.rb <gem file> [port]

require "digest"
require "net/http"
require "rubygems/package"
require "socket"

UPSTREAM = "https://rubygems.org"
file = ARGV.fetch(0)
data = File.binread(file)
spec = Gem::Package.new(file).spec
deps = spec.runtime_dependencies.map { |d| "#{d.name}:#{d.requirement.requirements.map { |r| r.join(' ') }.join('&')}" }
entry = "#{spec.version} #{deps.join(',')}|checksum:#{Digest::SHA256.hexdigest(data)},ruby:#{spec.required_ruby_version}\n"
published = Net::HTTP.get(URI("#{UPSTREAM}/info/#{spec.name}"))
info = published.match?(/^#{Regexp.escape(spec.version.to_s)} /) ? published : published + entry

server = TCPServer.new("0.0.0.0", Integer(ARGV.fetch(1, "9292")))
loop do
  Thread.new(server.accept) do |client|
    path = client.gets.to_s.split[1].to_s
    nil until ["\r\n", "\n", nil].include?(client.gets)
    body = { "/info/#{spec.name}" => info, "/gems/#{spec.full_name}.gem" => data }[path]
    client.write(body ? "HTTP/1.1 200 OK\r\n" : "HTTP/1.1 302 Found\r\nLocation: #{UPSTREAM}#{path}\r\n",
                 "Content-Length: #{body.to_s.bytesize}\r\nConnection: close\r\n\r\n", body.to_s)
  ensure
    client.close
  end
end
