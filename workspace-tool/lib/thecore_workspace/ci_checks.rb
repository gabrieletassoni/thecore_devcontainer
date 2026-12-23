# frozen_string_literal: true

require "yaml"

module ThecoreWorkspace
  # The checks a new repo's pull or merge requests must pass (Forge::Adapter#publish's
  # `checks`): every job of the CI thecore_generators wrote for it. GitHub names
  # each required check, so they are read from the generated workflow; GitLab
  # requires the pipeline as a whole.
  module CiChecks
    # The jobs of the ATOM CI line's reusable workflows that run on a pull
    # request, by name (thecore, atom-ci/v3): GitHub reports each one as
    # "<calling job> / <name>". Move them with the line. A required check nobody
    # reports would block every merge, and a job missing here blocks none.
    LINE_JOBS = {
      "atom-ci.yml" => ["Versions", "Lint", "Test suite", "SBOM", "Security", "Practices", "Pins", "Licences"],
      "host-test.yml" => ["Versions", "Test suite"]
    }.freeze
    PIPELINE = ["pipeline"].freeze

    module_function

    def of(dir, forge)
      return PIPELINE if forge == "gitlab"

      files = Dir[File.join(dir, ".github/workflows/*.yml")]
      raise Error, "#{dir} has no .github/workflows/: thecore_generators wrote no CI for it" if files.empty?

      files.flat_map { |file| workflow_checks(YAML.safe_load_file(file, aliases: true)) }
    end

    def workflow_checks(workflow)
      workflow.fetch("jobs").reject { |_id, job| job["if"].to_s.include?("'schedule'") }.flat_map do |id, job|
        name = job["name"] || id
        job["uses"] ? line_jobs(job["uses"]).map { |called| "#{name} / #{called}" } : [name]
      end
    end

    def line_jobs(uses)
      file = File.basename(uses.sub(/@.*/, ""))
      LINE_JOBS.fetch(file) { raise Error, "unknown reusable workflow #{uses}: its jobs cannot be required checks" }
    end
  end
end
