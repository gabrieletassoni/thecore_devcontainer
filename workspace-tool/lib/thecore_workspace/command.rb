# frozen_string_literal: true

module ThecoreWorkspace
  # One thecore-workspace command, and the command source: what each command's
  # `describe` says is all `help`, `help <command>` and the generated CLAUDE.md
  # command section (`help --markdown`, filled in by the renderer) ever print.
  #
  # Adding a command is adding one file to commands/:
  #
  #   class Commands::Sync < Command
  #     describe name: "sync", group: :current, order: 10,
  #              usage: "sync",
  #              intent: "Move every submodule to its tracked branch's tip and record the pointers.",
  #              use_when: "...", flows: "...",
  #              details: "optional longer text for `help sync`"
  #
  #     def options(opts)        # optional: OptionParser switches, listed by `help sync`
  #       opts.on("--dry-run", "Only print what would move") { @dry_run = true }
  #     end
  #
  #     def run(args)            # the arguments left after the options
  #       raise UsageError, "usage: thecore-workspace #{self.class.usage}" unless args.empty?
  #       ...                    # raise Error for a failure (exit 1); return normally for 0
  #     end
  #   end
  #
  # A command whose arguments go to another program untouched (db) calls
  # `pass_through_arguments!`: its arguments are not parsed for options.
  class Command
    # The groups of `help` and the CLAUDE.md section, in order (spec #76's Solution).
    GROUPS = {
      create: "Create",
      current: "Keep it current",
      atoms: "The ATOM loop",
      everyday: "Databases, status and help"
    }.freeze

    @registry = []

    class << self
      attr_reader :command_name, :group, :order, :usage, :intent, :use_when, :flows, :details

      def inherited(klass)
        super
        Command.registry << klass
      end

      def registry
        Command.instance_variable_get(:@registry)
      end

      # The command's entry in the command source. intent is one sentence (the
      # overview's line); use_when says when to run it; flows names the skill
      # flows (/tdd, /implement, ...) that run it, or says none does.
      def describe(name:, group:, usage:, intent:, use_when:, flows:, order: 50, details: nil)
        raise ArgumentError, "unknown group #{group}" unless GROUPS.key?(group)

        @command_name = name
        @group = group
        @order = order
        @usage = usage
        @intent = intent
        @use_when = use_when
        @flows = flows
        @details = details
      end

      def pass_through_arguments!
        @pass_through = true
      end

      def pass_through_arguments?
        @pass_through == true
      end

      # Every described command, in help's order: by group, then order, then name.
      def all
        groups = GROUPS.keys
        registry.select(&:command_name).sort_by { |c| [groups.index(c.group), c.order, c.command_name] }
      end

      def find(name)
        all.find { |c| c.command_name == name }
      end

      # The command's options, as `help <command>` lists them.
      def option_summary
        parser = OptionParser.new
        new.options(parser)
        parser.summarize.join
      end

      def invoke(argv)
        if %w[-h --help].include?(argv.first)
          $stdout.puts Reference.command_help(self)
          return
        end
        command = new
        unless pass_through_arguments?
          parser = OptionParser.new
          command.options(parser)
          begin
            argv = parser.parse(argv)
          rescue OptionParser::ParseError => e
            raise UsageError, "#{e.message}; usage: thecore-workspace #{usage}"
          end
        end
        command.run(argv)
      end
    end

    def options(_opts); end

    def run(_args)
      raise NotImplementedError, "#{self.class} must define run"
    end

    private

    def say(message)
      $stdout.puts message
    end

    def usage!
      raise UsageError, "usage: thecore-workspace #{self.class.usage}"
    end
  end

  # The command classes, one file each in commands/.
  module Commands; end
end
