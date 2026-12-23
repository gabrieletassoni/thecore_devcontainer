# frozen_string_literal: true

module ThecoreWorkspace
  module Commands
    # `help [command]`: the command source, printed (Reference).
    class Help < Command
      describe name: "help", group: :everyday, order: 90,
               usage: "help [command]",
               intent: "Explain every command by intent, or one command in full.",
               use_when: "whenever you are unsure which command does what you need; it says the same as CLAUDE.md's " \
                         "command section and the Workspace guide.",
               flows: "none: agents read CLAUDE.md's command section instead."

      def options(opts)
        opts.on("--markdown", "Print the generated CLAUDE.md's command section (the renderer uses it)") do
          @markdown = true
        end
      end

      def run(args)
        usage! if args.size > 1 || (@markdown && !args.empty?)
        return say(Reference.markdown) if @markdown
        return say(Reference.overview) if args.empty?

        command = Command.find(args.first) or
          raise Error, "no command '#{args.first}': `thecore-workspace help` lists the commands"
        say Reference.command_help(command)
      end
    end
  end
end
