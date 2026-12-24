# frozen_string_literal: true

module ThecoreWorkspace
  # Where the tool runs from: the dev image (/usr/share/thecore/workspace-tool,
  # the shell scripts on PATH) or a thecore_devcontainer checkout
  # (workspace-tool/, the scripts in scripts/).
  module Environment
    module_function

    # The workspace-tool folder.
    def root
      File.expand_path("../..", __dir__)
    end

    # The tool's own executable, for scripts that call it back (the renderer
    # fills CLAUDE.md's command section with `thecore-workspace help --markdown`).
    def executable
      File.join(root, "bin", "thecore-workspace")
    end

    def checkout
      dir = File.expand_path("..", root)
      dir if File.directory?(File.join(dir, "workspace-template")) && File.directory?(File.join(dir, "scripts"))
    end

    # The thecore_devcontainer version the tool belongs to: the dev image writes
    # it to VERSION at build time; a checkout has only its major.
    def version
      file = File.join(root, "VERSION")
      return File.read(file).strip if File.file?(file)

      major = checkout && File.read(File.join(checkout, "version")).strip
      "#{major || 0}.0.0.0-checkout"
    end

    # The thecore_generators version `--new` generates with: the one
    # Dockerfile.dev pins, which the dev image writes next to VERSION.
    def generators_version
      file = File.join(root, "THECORE_GENERATORS_VERSION")
      return File.read(file).strip if File.file?(file)

      pin = checkout && File.read(File.join(checkout, "Dockerfile.dev"))[/^ARG THECORE_GENERATORS_VERSION=(\S+)/, 1]
      pin || raise(Error, "no thecore_generators version is pinned here: run this in the dev image")
    end

    # The Thecore major, the first part of the version.
    def major
      number = version[/\A\d+/]
      return number.to_i if number

      raise Error, "this image's version, '#{version}', names no Thecore major: build it with " \
                   "--build-arg THECORE_IMAGE_VERSION=<major>.0.0.0-local"
    end

    # The path of one of thecore_devcontainer's scripts: the checkout's own when
    # running from one, else the dev image's on PATH.
    def script(name)
      if checkout
        path = File.join(checkout, "scripts", name)
        return path if File.executable?(path)
      end
      ENV.fetch("PATH", "").split(File::PATH_SEPARATOR).each do |dir|
        path = File.join(dir, name)
        return path if File.file?(path) && File.executable?(path)
      end
      raise Error, "#{name} not found (it ships in the dev image, /usr/bin)"
    end
  end
end
