# Create the first Workspace

A Workspace is one folder, and one git repo (the **umbrella**), holding your host apps, ATOMs and companions. You create it once for the whole team; the others [clone it](clone-a-workspace.md).

## 1. Create the folder

`thecore-workspace`, which creates and maintains Workspaces, is in the published dev image, so Docker is enough. In the folder that will contain the Workspace, run, with your own name instead of `my-workspace`:

```bash
docker run --rm --user "$(id -u):$(id -g)" \
  -v "$PWD:$PWD" -w "$PWD" \
  -e GIT_AUTHOR_NAME="$(git config user.name)" \
  -e GIT_AUTHOR_EMAIL="$(git config user.email)" \
  gabrieletassoni/vscode-devcontainers-thecore:3 \
  thecore-workspace new my-workspace
```

What each part does:

- `--rm`: the container is thrown away when the command ends.
- `--user`: it runs as you, so the files are yours and not root's.
- `-v` and `-w`: it sees the current folder, at the same path, and works in it.
- `GIT_AUTHOR_NAME` and `GIT_AUTHOR_EMAIL`: the first commit is signed with your git identity.
- `:3` is the Thecore major. The Workspace follows that major, on the branch `release/3`, and its container is pinned to the exact version of the image you ran, until an [update](../maintaining/update.md).

The name is also the name of the Workspace's containers: lowercase letters, digits, `-` and `_`.

You now have `my-workspace/`, a git repo with one commit: the devcontainer, `CLAUDE.md`, this guide and the empty folders. [Open it](open-a-workspace.md), log in to your forge as described there, and come back for the next step.

## 2. Put it on the forge

Do this before you change anything in the Workspace. In its terminal, with `<owner>` the account, organisation or group the repo goes under:

```bash
cd /tmp
thecore-workspace new my-workspace --forge github --owner <owner>    # or --forge gitlab
cd -
git remote add origin "$(git -C /tmp/my-workspace remote get-url origin)"
git fetch origin
git reset --hard origin/release/3
git branch -u origin/release/3
rm -rf /tmp/my-workspace
```

The second command makes the same Workspace again, only to create its repo on the forge, private, with the default branch and the protections already set ([What the forge gets](../creating/forge-setup.md)). The rest connects your folder to that repo. The first `docker run` could not do it: the dev image alone has no forge CLI, the opened Workspace has. On a GitLab of your own, give `--owner` the group's full URL, `https://<gitlab host>/<group>`.

A private repo on GitHub needs a paid plan for the protections, or the command refuses: [Private repos on GitHub](../creating/forge-setup.md#private-repos-on-github).

A Workspace with no forge works too, on your machine only.

## 3. Describe it

Fill in `WORKSPACE.md`: it is the one place for what is specific to your Workspace, and this guide sends you there every time.

- **Tracker**: where the tickets live, and how to reach them.
- **Forge**: a line of its own, `URL: https://<forge host>/<owner>`. New repos go there.
- **Gem servers**: if you have private ATOMs, a line of its own, `URL: https://<gem server>`.
- **Repos** and **Customers**: one line each, as you add them.

```bash
git commit -am "docs(workspace): describe this Workspace"
git push
```

## 4. Fill it

Add your host apps and ATOMs: [Creating](../creating/README.md).

Back to [Start](README.md).
