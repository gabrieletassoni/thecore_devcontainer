# frozen_string_literal: true

# Where a new repo goes (Forge.resolve, #91): the flags, WORKSPACE.md's Forge
# section, the umbrella's origin. test/workspace-tool.sh runs it in the dev
# image; the flags are also covered end to end there through `new`.

require "minitest/autorun"
require "tmpdir"
require "fileutils"
require_relative "../lib/thecore_workspace"

class ForgeResolveTest < Minitest::Test
  Target = ThecoreWorkspace::Forge::Target

  def setup
    @root = Dir.mktmpdir("forge-resolve")
    system("git", "init", "-q", @root, exception: true)
  end

  def teardown
    FileUtils.rm_rf(@root)
  end

  def resolve(**)
    ThecoreWorkspace::Forge.resolve(root: @root, **)
  end

  def workspace_md(forge_section)
    File.write(File.join(@root, "WORKSPACE.md"), <<~MD)
      # ws

      ## Tracker

      URL: https://tracker.example.test/not-the-forge

      ## Forge

      #{forge_section}

      ## Gem servers

      URL: https://gems.example.test/
    MD
  end

  def origin(url)
    system("git", "-C", @root, "remote", "add", "origin", url, exception: true)
  end

  def test_nothing_names_a_forge
    assert_nil resolve
  end

  def test_the_seeded_workspace_md_names_none
    template = File.expand_path("../../workspace-template/owned/WORKSPACE.md", __dir__)
    FileUtils.cp(template, @root)

    assert_nil resolve
  end

  def test_workspace_md_url_line_names_a_gitlab_group
    workspace_md("The forge.\n\n- **URL:** <https://gitlab.example.test/acme/apps>")

    assert_equal Target.new(kind: "gitlab", host: "gitlab.example.test", owner: "acme/apps"), resolve
  end

  def test_workspace_md_url_line_names_a_github_account
    workspace_md("URL: https://github.com/someone/")

    assert_equal Target.new(kind: "github", host: "github.com", owner: "someone"), resolve
  end

  def test_workspace_md_before_origin
    workspace_md("URL: https://github.com/someone")
    origin("git@gitlab.example.test:acme/apps/ws.git")

    assert_equal "github", resolve.kind
  end

  def test_scp_like_origin_gives_its_group
    origin("git@gitlab.example.test:acme/apps/ws.git")

    assert_equal Target.new(kind: "gitlab", host: "gitlab.example.test", owner: "acme/apps"), resolve
  end

  def test_https_origin_gives_its_owner
    origin("https://github.com/someone/ws.git")

    assert_equal Target.new(kind: "github", host: "github.com", owner: "someone"), resolve
  end

  def test_flags_before_workspace_md
    workspace_md("URL: https://github.com/someone")

    assert_equal Target.new(kind: "gitlab", host: "gitlab.com", owner: "group/sub"),
                 resolve(forge: "gitlab", owner: "group/sub")
  end

  def test_a_plain_gitlab_owner_is_on_the_workspace_s_own_gitlab
    workspace_md("URL: https://gitlab.example.test/acme")

    assert_equal Target.new(kind: "gitlab", host: "gitlab.example.test", owner: "other/group"),
                 resolve(forge: "gitlab", owner: "other/group")
  end

  def test_a_plain_gitlab_owner_is_on_the_origin_s_gitlab
    origin("git@git.example.test:acme/ws.git")

    assert_equal "git.example.test", resolve(forge: "gitlab", owner: "other").host
    assert_equal "github.com", resolve(forge: "github", owner: "other").host
  end

  def test_an_owner_url_names_the_forge
    assert_equal Target.new(kind: "gitlab", host: "git.example.test", owner: "team"),
                 resolve(owner: "https://git.example.test/team")
  end

  def test_a_forge_alone_is_the_workspace_s_owner_on_that_forge
    workspace_md("URL: https://gitlab.example.test/acme")

    assert_equal Target.new(kind: "gitlab", host: "gitlab.example.test", owner: "acme"), resolve(forge: "gitlab")
    assert_raises(ThecoreWorkspace::UsageError) { resolve(forge: "github") }
  end

  def test_unknown_forge_and_missing_owner_are_usage_errors
    assert_raises(ThecoreWorkspace::UsageError) { resolve(forge: "bitbucket", owner: "x") }
    assert_raises(ThecoreWorkspace::UsageError) { resolve(forge: "github") }
  end
end
