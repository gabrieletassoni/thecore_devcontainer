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
          form(:markdown)
        end
        opts.on("--reference", "Print the Workspace guide's command reference (the renderer writes it into " \
                               "docs/guide/reference/README.md)") do
          form(:guide_markdown)
        end
      end

      def run(args)
        usage! if args.size > 1 || (@form && !args.empty?)
        return say(Reference.public_send(@form)) if @form
        return say(Reference.overview) if args.empty?

        command = Command.find(args.first) or
          raise Error, "no command '#{args.first}': `thecore-workspace help` lists the commands"
        say Reference.command_help(command)
      end

      private

      # --markdown and --reference: one whole-source form at a time.
      def form(name)
        usage! if @form
        @form = name
      end
    end
  end
end
