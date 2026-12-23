# frozen_string_literal: true

require "open3"

module ThecoreWorkspace
  # git as the tool's commits need it.
  module Git
    module_function

    # The environment that makes the developer the author and committer of the
    # tool's commits: GIT_AUTHOR_NAME/EMAIL (the bootstrap one-liner passes them
    # into the container), else git's user.name/user.email. The committer is the
    # author unless GIT_COMMITTER_* say otherwise. Raises when there is none, so
    # a commit never gets an identity guessed from the container.
    def identity_env
      name = present(ENV.fetch("GIT_AUTHOR_NAME", nil)) || config("user.name")
      email = present(ENV.fetch("GIT_AUTHOR_EMAIL", nil)) || config("user.email")
      unless name && email
        raise Error, "no git identity: set git's user.name and user.email, or pass GIT_AUTHOR_NAME and " \
                     "GIT_AUTHOR_EMAIL (the bootstrap one-liner passes them from the host's git config)"
      end

      {
        "GIT_AUTHOR_NAME" => name, "GIT_AUTHOR_EMAIL" => email,
        "GIT_COMMITTER_NAME" => present(ENV.fetch("GIT_COMMITTER_NAME", nil)) || name,
        "GIT_COMMITTER_EMAIL" => present(ENV.fetch("GIT_COMMITTER_EMAIL", nil)) || email
      }
    end

    def run!(dir, *, env: {})
      Shell.run!("git", "-C", dir, *, env: env)
    end

    def config(key)
      out, _err, status = Open3.capture3("git", "config", "--get", key)
      status.success? ? present(out.strip) : nil
    end

    def present(value)
      value unless value.nil? || value.strip.empty?
    end
  end
end
