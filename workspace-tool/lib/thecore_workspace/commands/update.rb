# frozen_string_literal: true

module ThecoreWorkspace
  module Commands
    # `update [--to VERSION]`: the Workspace's generated files re-rendered by the
    # renderer of another dev image version of the same major, run with
    # `docker run` against the host daemon, the derived devcontainer pinned to
    # it, the stamp rewritten and one commit. Refuses, naming them, when generated
    # files were edited by hand; there is no force flag.
    class Update < Command
      describe name: "update", group: :current, order: 30,
               usage: "update [--to VERSION]",
               intent: "Re-render the Workspace's generated files from a given or the latest published " \
                       "thecore_devcontainer version of its major, and pin its devcontainer to that version.",
               use_when: "to take template fixes and a newer dev image; it refuses while a generated file " \
                         "differs from its stamp: put the change in thecore_devcontainer's template instead.",
               flows: "none: a person decides when the Workspace moves to another version.",
               details: "Generated files: .devcontainer/, CLAUDE.md and docs/guide/, as listed in the " \
                        "version stamp (.thecore-workspace-stamp.json). Workspace-owned files (WORKSPACE.*, " \
                        "GLOSSARY.md, docs/adr/, .devcontainer/.env) are never touched. VERSION is a " \
                        "published dev image tag of the Workspace's major (MAJOR.YEAR.MONTH.DAY). " \
                        "Needs the Docker CLI and the host daemon (the Workspace devcontainer has both). " \
                        "The commit holds only the update; rebuild the devcontainer afterwards."

      STAMP_PATHS = [".devcontainer", "docs/guide", "CLAUDE.md", ".gitignore", Stamp::FILE].freeze

      def options(opts)
        opts.on("--to VERSION", "The dev image version (default: the latest published of the major)") do |v|
          raise UsageError, "--to #{v}: not a version (MAJOR.YEAR.MONTH.DAY)" unless DevImage::VERSION.match?(v)

          @to = v
        end
      end

      def run(args)
        usage! unless args.empty?
        root = workspace_root
        stamp = Stamp.read(root)
        refuse_hand_edits!(root)
        major = stamp.fetch("major")
        version = target_version(major)
        identity = Git.identity_env
        image = DevImage.reference(version)
        files = render(root, image, stamp.fetch("name"), major)
        pin!(root, image, major)
        Stamp.write(root, version: version, name: stamp.fetch("name"), major: major, files: files)
        commit(root, version, stamp.fetch("files").keys | files, identity)
      end

      private

      # The umbrella: the nearest folder up from here with a version stamp.
      def workspace_root
        dir = Dir.pwd
        loop do
          return dir if File.file?(Stamp.path(dir))

          parent = File.dirname(dir)
          raise Error, "not in a Workspace: no #{Stamp::FILE} here or above #{Dir.pwd}" if parent == dir

          dir = parent
        end
      end

      def refuse_hand_edits!(root)
        edited = Stamp.edited_files(root)
        return if edited.empty?

        raise Error, "refusing to update: generated files differ from the version stamp (edited by hand or " \
                     "removed): #{edited.join(', ')}. Restore them (git checkout -- <file>) and make the " \
                     "change in thecore_devcontainer's Workspace template instead; there is no force flag."
      end

      def target_version(major)
        version = @to || DevImage.latest(major)
        return version if version.split(".").first.to_i == major

        raise Error, "#{version} is not a Thecore #{major} version: update stays within the Workspace's major"
      end

      # The renderer of that image, as the current user, on the Workspace
      # mounted at its own path (the devcontainer's path is the host's). Its
      # manifest comes back on stdout.
      def render(root, image, name, major)
        say "Rendering #{root} with #{image}..."
        script = 'THECORE_WORKSPACE_MANIFEST=/tmp/manifest thecore-workspace-render.sh "$@" >&2 && cat /tmp/manifest'
        out = Shell.run!("docker", "run", "--rm", "--user", "#{Process.uid}:#{Process.gid}",
                         "-v", "#{root}:#{root}", "-w", root, "--entrypoint", "bash", image,
                         "-c", script, "render", root, name, major.to_s)
        out.lines(chomp: true).reject(&:empty?)
      end

      # The derived devcontainer's dev image: the Dockerfile's FROM default and
      # the image compose passes to it, both the exact version.
      def pin!(root, image, major)
        floating = /#{Regexp.escape(DevImage::REPOSITORY)}:#{major}\b/
        %w[.devcontainer/Dockerfile .devcontainer/docker-compose.yml].each do |rel|
          file = File.join(root, rel)
          text = File.read(file)
          raise Error, "#{rel} names no #{DevImage::REPOSITORY}:#{major} to pin" unless text.match?(floating)

          File.write(file, text.gsub(floating, image))
        end
      end

      def commit(root, version, paths, identity)
        paths = (STAMP_PATHS + paths).uniq
        Git.run!(root, "add", "-A", "--", *paths)
        if Git.run!(root, "diff", "--cached", "--name-only", "--", *paths).strip.empty?
          say "The Workspace is already at thecore_devcontainer #{version}: nothing to update."
          return
        end
        Git.run!(root, "commit", "-q", "-m", "chore(workspace): update generated files to thecore_devcontainer " \
                                             "#{version}", "--", *paths, env: identity)
        say "Updated the Workspace's generated files to thecore_devcontainer #{version} and committed them."
        say "Next: rebuild the devcontainer (VS Code: \"Dev Containers: Rebuild Container\", or " \
            "`devcontainer up --workspace-folder #{root} --remove-existing-container` on the host)."
      end
    end
  end
end
