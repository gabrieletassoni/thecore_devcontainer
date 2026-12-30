# frozen_string_literal: true

# The GitLab adapter's branch protection against the fake glab
# (test/fixtures/fake-forge), when GitLab's own protection of the first pushed
# branch lands late or never goes away (#113). test/workspace-tool.sh runs it in
# the dev image; the usual case is covered end to end there through `new`.

require "minitest/autorun"
require "tmpdir"
require "fileutils"
require "json"
require_relative "../lib/thecore_workspace"

class GitLabProtectBranchTest < Minitest::Test
  FAKE_FORGE = File.expand_path("../../test/fixtures/fake-forge", __dir__)
  # The working rules' protection: no direct push, Maintainers merge, no force push.
  WANTED = { "push" => [0], "merge" => [40], "allow_force_push" => false }.freeze

  def setup
    @root = Dir.mktmpdir("gitlab-protect")
    @env = { "PATH" => ENV.fetch("PATH"), "FAKE_FORGE_ROOT" => ENV.fetch("FAKE_FORGE_ROOT", nil),
             "FAKE_GITLAB_AUTO_PROTECTION" => ENV.fetch("FAKE_GITLAB_AUTO_PROTECTION", nil),
             "FAKE_GITLAB_PROTECTION_TAKEN" => ENV.fetch("FAKE_GITLAB_PROTECTION_TAKEN", nil),
             "FAKE_GITLAB_PROTECTION_REFUSAL" => ENV.fetch("FAKE_GITLAB_PROTECTION_REFUSAL", nil) }
    ENV["PATH"] = "#{FAKE_FORGE}#{File::PATH_SEPARATOR}#{ENV.fetch('PATH')}"
    ENV["FAKE_FORGE_ROOT"] = File.join(@root, "forge")
    FileUtils.mkdir_p(ENV.fetch("FAKE_FORGE_ROOT"))
    @dir = File.join(@root, "repo")
    git = %w[git -c user.name=t -c user.email=t@example.test]
    system(*git, "init", "-q", "-b", "release/3", @dir, exception: true)
    system(*git, "-C", @dir, "commit", "-q", "--allow-empty", "-m", "first", exception: true)
    target = ThecoreWorkspace::Forge::Target.new(kind: "gitlab", host: "gitlab.example.test", owner: "acme")
    @adapter = ThecoreWorkspace::Forge.adapter(target)
  end

  def teardown
    @env.each { |k, v| ENV[k] = v }
    FileUtils.rm_rf(@root)
  end

  def publish
    @adapter.publish(@dir, "ws", branch: "release/3", checks: ["pipeline"])
  end

  def protection
    project = JSON.parse(File.read(File.join(ENV.fetch("FAKE_FORGE_ROOT"), "state.json")))["projects"].values.first
    out = ThecoreWorkspace::Shell.run!("glab", "api", "--hostname", "gitlab.example.test",
                                       "projects/#{project.fetch('id')}/protected_branches/release%2F3")
    got = JSON.parse(out)
    { "push" => got.fetch("push_access_levels").map { |l| l.fetch("access_level") },
      "merge" => got.fetch("merge_access_levels").map { |l| l.fetch("access_level") },
      "allow_force_push" => got.fetch("allow_force_push") }
  end

  def test_the_default_protection_already_there_is_replaced
    publish

    assert_equal WANTED, protection
  end

  def test_a_default_protection_landing_after_the_delete_is_replaced
    ENV["FAKE_GITLAB_AUTO_PROTECTION"] = "late"

    publish

    assert_equal WANTED, protection
  end

  def test_a_default_protection_that_never_goes_away_fails_naming_the_call
    ENV["FAKE_GITLAB_AUTO_PROTECTION"] = "stuck"

    error = assert_raises(ThecoreWorkspace::Error) { publish }
    assert_match(%r{POST projects/\d+/protected_branches: .*already exists}, error.message)
  end

  # The same race caught by GitLab's validation instead: 422, which glab prints
  # without its status (#113).
  def test_a_late_default_protection_refused_as_a_taken_name_is_replaced
    ENV["FAKE_GITLAB_AUTO_PROTECTION"] = "late"
    ENV["FAKE_GITLAB_PROTECTION_TAKEN"] = "1"

    publish

    assert_equal WANTED, protection
  end

  def test_another_validation_error_fails_at_once
    ENV["FAKE_GITLAB_PROTECTION_REFUSAL"] = "Name can't be blank"

    error = assert_raises(ThecoreWorkspace::Error) { publish }
    assert_match(%r{POST projects/\d+/protected_branches: .*Name can't be blank}, error.message)
    assert_equal 1, calls("POST", %r{/protected_branches\z})
  end

  def calls(method, endpoint)
    File.readlines(File.join(ENV.fetch("FAKE_FORGE_ROOT"), "calls.jsonl")).map { |l| JSON.parse(l) }
        .count { |c| c["method"] == method && c["endpoint"].match?(endpoint) }
  end
end
