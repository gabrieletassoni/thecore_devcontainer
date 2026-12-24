# frozen_string_literal: true

require "optparse"

require_relative "thecore_workspace/errors"
require_relative "thecore_workspace/environment"
require_relative "thecore_workspace/shell"
require_relative "thecore_workspace/git"
require_relative "thecore_workspace/stamp"
require_relative "thecore_workspace/renderer"
require_relative "thecore_workspace/ci_checks"
require_relative "thecore_workspace/forge"
require_relative "thecore_workspace/dev_image"
require_relative "thecore_workspace/command"
require_relative "thecore_workspace/reference"

# Every file in commands/ defines one command: adding a command is adding a file
# there (see Command).
Dir[File.join(__dir__, "thecore_workspace", "commands", "*.rb")].each { |f| require f }

module ThecoreWorkspace
  # Dispatches `thecore-workspace <command> [args]` to the command's class.
  # Exit codes: 0 success, 1 a command's failure (Error), 2 a usage error.
  module CLI
    module_function

    def main(argv)
      argv = argv.dup
      first = argv.shift
      case first
      when nil, "-h", "--help" then $stdout.puts Reference.overview
      when "-v", "--version" then $stdout.puts Environment.version
      else
        klass = Command.find(first) or
          raise UsageError, "unknown command '#{first}': `thecore-workspace help` lists the commands"
        klass.invoke(argv)
      end
      0
    rescue Error => e
      warn "thecore-workspace: #{e.message}" unless e.silent?
      e.status
    end
  end
end
