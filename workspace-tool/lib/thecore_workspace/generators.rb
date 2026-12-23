# frozen_string_literal: true

module ThecoreWorkspace
  # thecore_generators as the dev image pins it: the App template and the ATOM
  # generator `add-app --new` and `add-atom --new` run. Always the exact version
  # in Environment.generators_version, never another installed one, so the same
  # image always generates the same repo; the Rails is the image's, the newest
  # installed that version accepts. Both write content only, in a folder of the
  # Workspace: the repo, the forge and the submodule are NewRepo's.
  module Generators
    GEM = "thecore_generators"
    # What the generated repo's own commands run with, not this process's: no
    # Gemfile of the caller, no DATABASE_URL (it would win over the standard
    # database.yml), gems in the repo's own vendor/bundle as AddRepo sets it.
    ENVIRONMENT = { "BUNDLE_GEMFILE" => nil, "BUNDLE_APP_CONFIG" => nil, "RUBYOPT" => nil, "DATABASE_URL" => nil,
                    "BUNDLE_PATH" => "vendor/bundle" }.freeze

    module_function

    def version
      spec.version.to_s
    end

    def spec
      pinned = Environment.generators_version
      Gem::Specification.find_by_name(GEM, "= #{pinned}")
    rescue Gem::MissingSpecError
      raise Error, "#{GEM} #{pinned} is not installed: run this in the Workspace's devcontainer, whose dev image has it"
    end

    def rails_version
      requirement = spec.runtime_dependencies.find { |d| d.name == "rails" }.requirement
      found = Gem::Specification.find_all_by_name("rails", requirement).map(&:version).max
      found&.to_s || raise(Error, "no Rails #{requirement} is installed: #{GEM} #{version} needs one")
    end

    # A host app in parent/name: `rails new` with the App template, installers included.
    def app(parent, name, forge:, licence: nil)
      env = { "THECORE_APP_TEMPLATE_NON_INTERACTIVE" => "1", "THECORE_APP_TEMPLATE_RUN_INSTALLERS" => "true",
              "THECORE_APP_TEMPLATE_FORGE" => forge, "THECORE_APP_TEMPLATE_LICENCE" => licence }
      generate(parent, "rails", "_#{rails_version}_", "new", name, "--database=postgresql", "--skip-git",
               "-m", File.join(spec.full_gem_path, "lib/templates/app_template.rb"), env: env)
    end

    # An ATOM in parent/name: `thecore:atom` through its executable, outside any app.
    def atom(parent, name, **options)
      flags = options.compact.map { |key, value| "--#{key.to_s.tr('_', '-')}=#{value}" }
      generate(parent, "thecore-atom", "_#{version}_", name, "--non-interactive", *flags)
    end

    def generate(parent, *cmd, env: {})
      status = Shell.pass_through(*cmd, env: ENVIRONMENT.merge(env), chdir: parent)
      raise Error, "#{cmd.first} failed (exit #{status})" unless status.zero?
    rescue Errno::ENOENT
      raise Error, "#{cmd.first} not found on PATH"
    end
  end
end
