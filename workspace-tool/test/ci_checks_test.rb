# frozen_string_literal: true

# The required checks of a new repo (CiChecks, #92), read from the CI
# thecore_generators wrote. test/workspace-tool.sh runs it in the dev image,
# with the real generated repos.

require "minitest/autorun"
require "tmpdir"
require "fileutils"
require_relative "../lib/thecore_workspace"

class CiChecksTest < Minitest::Test
  def setup
    @dir = Dir.mktmpdir("ci-checks")
    FileUtils.mkdir_p(File.join(@dir, ".github/workflows"))
  end

  def teardown
    FileUtils.rm_rf(@dir)
  end

  def checks(jobs)
    File.write(File.join(@dir, ".github/workflows/ci.yml"), "on:\n  push:\njobs:\n#{jobs}")
    ThecoreWorkspace::CiChecks.of(@dir)
  end

  def test_a_job_is_its_name_or_id
    assert_equal %w[Lint pins], checks(<<-YAML)
  lint:
    name: Lint
  pins:
    runs-on: ubuntu-latest
    YAML
  end

  def test_a_line_workflow_is_each_of_its_jobs
    assert_equal ["test / Versions", "test / Test suite"], checks(<<-YAML)
  test:
    uses: someone/line/.github/workflows/host-test.yml@atom-ci/v3
    YAML
  end

  def test_a_nightly_job_is_no_check
    assert_equal ["lint"], checks(<<-YAML)
  lint:
    runs-on: ubuntu-latest
  nightly:
    if: always() && github.event_name == 'schedule'
    YAML
  end

  def test_an_unknown_reusable_workflow_is_an_error
    assert_raises(ThecoreWorkspace::Error) { checks("  x:\n    uses: a/b/.github/workflows/other.yml@main\n") }
  end

  def test_a_repo_with_no_workflow_is_an_error
    assert_raises(ThecoreWorkspace::Error) { ThecoreWorkspace::CiChecks.of(@dir) }
  end

  def test_gitlab_requires_the_pipeline
    target = ThecoreWorkspace::Forge::Target.new(kind: "gitlab", host: "gitlab.example.test", owner: "acme")

    assert_equal ["pipeline"], ThecoreWorkspace::Forge.adapter(target).required_checks(@dir)
  end
end
