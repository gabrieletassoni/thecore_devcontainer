# frozen_string_literal: true

module ThecoreWorkspace
  # Prints the command source (Command.describe of every command) in its three
  # forms: the overview (`help`), one command (`help <command>`, `<command>
  # --help`) and the Markdown section of the generated CLAUDE.md (`help
  # --markdown`). Nothing else describes the commands.
  module Reference
    module_function

    def overview
      commands = Command.all
      width = commands.map { |c| c.command_name.length }.max
      lines = ["thecore-workspace #{Environment.version}: creates and maintains a Thecore Workspace.", ""]
      by_group(commands).each do |title, cmds|
        lines << title
        cmds.each { |c| lines << "  #{c.command_name.ljust(width)}  #{c.intent}" }
        lines << ""
      end
      lines << "`thecore-workspace help <command>` explains one command: when to use it and which skill flows run it."
      lines.join("\n")
    end

    def command_help(command)
      lines = ["Usage: thecore-workspace #{command.usage}", "", command.intent, "",
               "When to use: #{command.use_when}", "Skill flows: #{command.flows}"]
      lines.push("", command.details) if command.details
      options = command.option_summary
      lines.push("", "Options:", options.chomp) unless options.empty?
      lines.join("\n")
    end

    # The body of CLAUDE.md's command section (between its markers). It must not
    # contain an import-like token outside code spans (test/workspace.sh).
    def markdown
      lines = ["Every change to this Workspace's shape goes through `thecore-workspace`, " \
               "run in the devcontainer by agents and people alike; " \
               "`thecore-workspace help <command>` says the same in a terminal."]
      by_group(Command.all).each do |title, cmds|
        lines << "" << "### #{title}" << ""
        cmds.each do |c|
          lines << "- `thecore-workspace #{c.usage}`: #{c.intent}"
          lines << "  - When to use: #{c.use_when}"
          lines << "  - Skill flows: #{c.flows}"
        end
      end
      lines.join("\n")
    end

    def by_group(commands)
      Command::GROUPS.filter_map do |key, title|
        cmds = commands.select { |c| c.group == key }
        [title, cmds] unless cmds.empty?
      end
    end
  end
end
