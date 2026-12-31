# Prerequisites

Everything you develop with (Ruby, Rails, Postgres, Node, the forge CLIs, `thecore-workspace` itself) is in the Workspace's container. Your machine needs only four things: Docker, git, VS Code with the Dev Containers extension, and an account on the forge.

Linux is the platform a Workspace is made for. macOS works through Docker Desktop, Windows through Docker Desktop or Docker inside WSL, both as best effort.

## Linux

1. **Docker Engine** with the compose plugin: [install it for your distribution](https://docs.docker.com/engine/install/), then [let your user run it without sudo](https://docs.docker.com/engine/install/linux-postinstall/). Log out and in again.
2. **git**, from your distribution's packages.
3. **[VS Code](https://code.visualstudio.com/)** with its [Dev Containers extension](https://code.visualstudio.com/docs/devcontainers/containers).

## macOS

1. **[Docker Desktop](https://docs.docker.com/desktop/setup/install/mac-install/)**, running.
2. **git**: `git --version` offers to install it.
3. **VS Code** with the Dev Containers extension, as above.

Keep your Workspaces under your home folder, which Docker Desktop shares with its containers.

## Windows

A Workspace lives inside WSL, never on a Windows drive: from a Windows path the container can't take your identity, and it is slow.

1. **WSL 2** with a Linux distribution (`wsl --install` in PowerShell).
2. **Docker**, one of the two, never both:
   - **[Docker Desktop](https://docs.docker.com/desktop/setup/install/windows-install/)**, with its WSL 2 engine and [the WSL integration](https://docs.docker.com/desktop/features/wsl/) turned on for that distribution. Not with Docker VMM, its other engine: there Dev Containers can't reach Docker from WSL.
   - **Docker Engine inside the distribution**, without Docker Desktop: [Docker in WSL](../annexes/docker-in-wsl.md).
3. **git**, inside the distribution.
4. **VS Code** on Windows, with the Dev Containers and [WSL](https://code.visualstudio.com/docs/remote/wsl) extensions.

From here on, run every command of this guide in the distribution's terminal, in a folder under its home (`~`), and open VS Code from there with `code .`.

## Docker Desktop's credential helper

Docker Desktop writes `"credsStore": "desktop"` in `~/.docker/config.json`. The container uses the same file but does not have that helper, so a `docker pull` run **inside** the Workspace fails with `docker-credential-desktop: executable file not found`. Pull the image from a terminal **outside** the container instead: what is already on the machine is used as it is, inside too.

## Git and the forge

Say who you are, once, on your machine: your commits carry it.

```bash
git config --global user.name "Your Name"
git config --global user.email "you@example.com"
```

You need an account on the forge, with access to the repos you will work on. Your machine's git must be able to clone from it, by SSH or HTTPS, only if you [clone a Workspace](clone-a-workspace.md). For SSH, see [SSH keys](../annexes/ssh-keys.md); with a personal and a work account, [Several GitHub accounts](../annexes/github-accounts.md).

You don't have to install the forge CLIs, `gh` for GitHub and `glab` for GitLab: they are in the container, where you log in once ([Open a Workspace](open-a-workspace.md#3-log-in-once)). Which forge your Workspace uses is in the Forge section of its `WORKSPACE.md`. The same goes for `odooly`, the command line for a tracker on Odoo.

## Check

```bash
docker run --rm hello-world       # without sudo
docker compose version            # 2 or later
git config --global user.name
```

Next: [Create the first Workspace](first-workspace.md) or [Clone a Workspace](clone-a-workspace.md). Back to [Start](README.md).
