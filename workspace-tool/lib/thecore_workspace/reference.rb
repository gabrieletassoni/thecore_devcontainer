# frozen_string_literal: true

module ThecoreWorkspace
  # Prints the command source (Command.describe of every command) in its four
  # forms: the overview (`help`), one command (`help <command>`, `<command>
  # --help`), the Markdown section of the generated CLAUDE.md (`help
  # --markdown`) and the Workspace guide's command reference (`help
  # --reference`). Its users read no other reference.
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
          lines << "- `thecore-workspace #{c.usage}`: #{prose(c.intent)}"
          lines << "  - When to use: #{prose(c.use_when)}"
          lines << "  - Skill flows: #{prose(c.flows)}"
        end
      end
      lines.join("\n")
    end

    # The body of the Workspace guide's reference page (docs/guide/reference/README.md,
    # between its markers): every command in full, one heading each, so the guide's
    # consistency check (bin/check-workspace-guide) finds `### <name>` for each.
    def guide_markdown
      lines = ["Every `thecore-workspace` command, by intent, generated from the tool's command source: " \
               "`thecore-workspace help <command>` prints the same in a terminal."]
      by_group(Command.all).each do |title, cmds|
        lines << "" << "## #{title}"
        cmds.each { |c| lines.concat(["", "### #{c.command_name}", ""], guide_entry(c)) }
      end
      lines.join("\n")
    end

    def guide_entry(command)
      lines = ["```", "thecore-workspace #{command.usage}", "```", "", prose(command.intent), "",
               "- When to use: #{prose(command.use_when)}", "- Skill flows: #{prose(command.flows)}"]
      lines.push("", prose(command.details)) if command.details
      options = command.option_summary
      lines.push("", "Options:", "", "```", options.chomp, "```") unless options.empty?
      lines
    end

    # Plain text as Markdown prose: a `<name>` placeholder must not read as an HTML tag,
    # nor a backslash as an escape. Code spans are left alone: nothing is escaped there.
    def prose(text)
      text.gsub(/`[^`]*`|[\\<]/) { |match| match.start_with?("`") ? match : "\\#{match}" }
    end

    def by_group(commands)
      Command::GROUPS.filter_map do |key, title|
        cmds = commands.select { |c| c.group == key }
        [title, cmds] unless cmds.empty?
      end
    end
  end
end
