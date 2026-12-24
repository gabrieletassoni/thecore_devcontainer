# Docker in WSL without Docker Desktop

On Windows, Docker can run inside the WSL distribution, as on any Linux machine. Choose it when you don't want Docker Desktop, or can't use it: larger companies and government bodies need [a paid subscription](https://docs.docker.com/subscription/desktop-license/). A Workspace works the same with either.

Use one of the two, never both on the same distribution: they conflict. If Docker Desktop is installed, uninstall it, or turn off its WSL integration for this distribution.

## 1. Install WSL 2

In PowerShell, as administrator:

```powershell
wsl --install
```

Restart Windows when asked, open **Ubuntu** from the Start menu and create your Linux user. If you already had WSL:

```powershell
wsl --update
wsl --list --verbose      # VERSION must be 2 for your distribution
```

Microsoft's page: [Install WSL](https://learn.microsoft.com/en-us/windows/wsl/install).

## 2. Check systemd

systemd starts Docker when the distribution starts. The Ubuntu that `wsl --install` gives you has it on. In the distribution's terminal:

```bash
ps -p 1 -o comm=          # must say systemd
```

If it says anything else, add these lines to `/etc/wsl.conf` (`sudo nano /etc/wsl.conf`):

```ini
[boot]
systemd=true
```

Then run `wsl --shutdown` in PowerShell, open the distribution again and repeat the check. Microsoft's page: [systemd in WSL](https://learn.microsoft.com/en-us/windows/wsl/systemd).

## 3. Install Docker Engine

In the distribution, follow Docker's own page: [Ubuntu](https://docs.docker.com/engine/install/ubuntu/#install-using-the-repository) or [another distribution](https://docs.docker.com/engine/install/).

1. Remove the packages it lists as conflicting, such as `docker.io`.
2. Add Docker's `apt` repository, and copy the commands from that page, not from an old guide: the way to add the repository and its key has changed over time.
3. Install all the packages it names. The `docker-compose-plugin` among them is needed too.

Don't use the distribution's own `docker.io` package, nor the snap: VS Code doesn't support the snap.

## 4. Use Docker without sudo

```bash
sudo usermod -aG docker "$USER"
```

Close the distribution with `wsl --shutdown` in PowerShell and open it again, so that the group counts everywhere, VS Code included. Then:

```bash
docker run --rm hello-world
docker compose version            # 2 or later
```

**What the group implies.** Whoever is in `docker` can start a container that sees the whole disk as root: every program you run as this user has [root's power over the distribution](https://docs.docker.com/engine/security/#docker-daemon-attack-surface), without a password. For a distribution only you use, that is the normal choice. Don't add other people's users to it, and don't open Docker's port to the network.

Docker's [rootless mode](https://docs.docker.com/engine/security/rootless/) avoids this, but a Workspace doesn't support it: the container works with your user's own number, which rootless mode maps to another one, so it could not write your files.

## 5. Open a Workspace

1. In Windows, install VS Code with the [WSL](https://code.visualstudio.com/docs/remote/wsl) and [Dev Containers](https://code.visualstudio.com/docs/devcontainers/containers) extensions. Don't install VS Code in the distribution.
2. In the distribution, keep the Workspace under your home, never under `/mnt/c`, and open it from there:

   ```bash
   cd ~/my-workspace
   code .
   ```

3. The bottom left corner says **WSL**. Now run **Dev Containers: Reopen in Container**.

For a folder in WSL, VS Code uses the Docker of that distribution: there is nothing to set. From here on the guide is the same as for Linux: [Open a Workspace](../start/open-a-workspace.md).

## What is different from Docker Desktop

- **Docker lives as long as the distribution.** WSL stops it a little after you close its last window, VS Code's included, and the containers stop with it; systemd doesn't keep it on. The data stays, and Docker starts again when you open the distribution.
- **You update it,** with the distribution's packages: `sudo apt update && sudo apt upgrade`.
- **No credential helper** is written in `~/.docker/config.json`, so the [error with Docker Desktop's one](../start/prerequisites.md#docker-desktops-credential-helper) doesn't occur. If you used Docker Desktop before, delete its `"credsStore"` line.
- **Pages your app serves** open in Windows' browser as `localhost`, as before.

WSL's own container command, `wslc`, is another tool: a Workspace doesn't use it.

## If it doesn't work

- `Cannot connect to the Docker daemon`: `systemctl status docker` says why; `sudo systemctl enable --now docker` starts it, now and at every start.
- `permission denied` on `docker.sock`: the terminal, or VS Code, is older than step 4. Close all, run `wsl --shutdown`, open again.
- VS Code says that Docker Desktop is required: it can't find `docker` in the distribution. Check step 4 in its terminal, and that `code .` was run there.

Next: [SSH keys](ssh-keys.md), if you use them. Back to [Prerequisites](../start/prerequisites.md#windows) or the [annexes](README.md).
