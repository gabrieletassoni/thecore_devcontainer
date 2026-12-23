# frozen_string_literal: true

require "open3"

module ThecoreWorkspace
  # Runs the programs the tool shells out to (git, Bundler, docker, gh, glab and
  # thecore_devcontainer's scripts).
  module Shell
    module_function

    # Runs cmd, returns its stdout; raises Error with its output when it fails,
    # or when the program is not installed.
    def run!(*cmd, env: {}, chdir: Dir.pwd, stdin_data: "")
      out, err, status = Open3.capture3(env, *cmd, chdir: chdir, stdin_data: stdin_data)
      return out if status.success?

      raise Error, "#{cmd.first} failed (exit #{status.exitstatus}): #{(err + out).strip}"
    rescue Errno::ENOENT
      raise Error, "#{cmd.first} is not installed"
    end

    # Runs cmd with the terminal's stdin, stdout and stderr; returns its exit code.
    def pass_through(*cmd, env: {}, chdir: Dir.pwd)
      _pid, status = Process.wait2(Process.spawn(env, *cmd, chdir: chdir))
      status.exitstatus || 1
    end
  end
end
