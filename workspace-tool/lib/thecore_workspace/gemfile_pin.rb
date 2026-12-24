# frozen_string_literal: true

module ThecoreWorkspace
  # Adds an ATOM to a host app's Gemfile in the one allowed form ("One way to pin
  # ATOMs in host app Gemfiles", checked by the ATOM CI line's pin check):
  # `gem "NAME", "~> X.Y"`, at the top level for a gem from rubygems.org, or
  # inside its private server's single `source "…" do … end` block, which is
  # created when the Gemfile has none for that server.
  module GemfilePin
    DEFAULT_SOURCES = %w[https://rubygems.org http://rubygems.org].freeze
    SOURCE_BLOCK = /\A(\s*)source[ (]\s*["']([^"']+)["']\s*\)?\s+do\s*(#.*)?\z/

    module_function

    def requirement(version)
      "~> #{Gem::Version.new(version).segments.first(2).join('.')}"
    end

    def private_source?(source)
      !source.to_s.empty? && !DEFAULT_SOURCES.include?(normalize(source))
    end

    def present?(text, name)
      text.match?(/^\s*gem[ (]\s*["']#{Regexp.escape(name)}["']/)
    end

    # The Gemfile text with the ATOM added, or nil when it already names it.
    def add(text, name:, version:, source: nil)
      return if present?(text, name)

      line = %(gem "#{name}", "#{requirement(version)}")
      lines = text.lines(chomp: true)
      lines.pop while lines.last&.strip&.empty?
      private_source?(source) ? add_to_block(lines, line, source) : lines.push("", line)
      "#{lines.join("\n")}\n"
    end

    def add_to_block(lines, line, source)
      start = lines.index { |l| (m = SOURCE_BLOCK.match(l)) && normalize(m[2]) == normalize(source) }
      return lines.push("", %(source "#{normalize(source)}" do), "  #{line}", "end") unless start

      indent = SOURCE_BLOCK.match(lines[start])[1]
      finish = ((start + 1)...lines.size).find { |i| lines[i].match?(/\A#{indent}end\b/) }
      raise Error, "the Gemfile's `source \"#{source}\" do` block has no `end`" unless finish

      lines.insert(finish, "#{indent}  #{line}")
    end

    def normalize(url)
      url.to_s.strip.chomp("/")
    end
  end
end
