# Several GitHub accounts

For one machine with, say, a personal and a work GitHub account. GitHub recognises you by the key or the token you show, and takes the first valid one: with two accounts the wrong one gets in, and you read `Permission denied to <the other account>` or `Repository not found`. This page makes the **folder** decide.

First ask whether you need two: one account can belong to many organisations, with a different email for the notifications of each.

The examples have a personal account, used everywhere, and a work account, used under `~/work`. All of this is on your machine (on Windows, in the WSL distribution); step 6 is about the container.

## 1. A folder for the second account

Keep every Workspace and repo of the work account under one folder, `~/work`. A Workspace belongs to one account: the umbrella and its submodules follow the folder.

## 2. A key for each account

As in [SSH keys](ssh-keys.md), but give each file a name:

```bash
ssh-keygen -t ecdsa -b 384 -C "laptop-personal" -f ~/.ssh/id_ecdsa_personal
ssh-keygen -t ecdsa -b 384 -C "laptop-work" -f ~/.ssh/id_ecdsa_work
ssh-add ~/.ssh/id_ecdsa_personal ~/.ssh/id_ecdsa_work
```

Add each public key to its own account: GitHub refuses the same key on two. An existing key can stay as it is, with its own name in the next steps.

In `~/.ssh/config`, don't write an `IdentityFile` for `github.com`: it would be offered together with the key chosen below, and the wrong one could win.

## 3. The account you use everywhere

In `~/.gitconfig`, with your own values:

```ini
[user]
	name = Your Name
	email = you@example.com
[core]
	sshCommand = ssh -i ~/.ssh/id_ecdsa_personal -o IdentitiesOnly=yes
[url "git@github.com:"]
	insteadOf = https://github.com/
[includeIf "gitdir:~/work/"]
	path = ~/.config/git/work
```

- `IdentitiesOnly=yes` makes SSH offer that key only, even if the agent holds others.
- `insteadOf` uses SSH for HTTPS addresses too, such as those of the repos `thecore-workspace` creates.
- `includeIf` adds the other file for every repo under `~/work/`. Keep the final `/`, and keep these two lines **last**: the last value wins.

Another forge you reach by SSH gets the same key. To give it another one, add a last `includeIf` for its address, `[includeIf "hasconfig:remote.*.url:git@<forge host>:*/**"]`, with a file of its own like that of step 4.

## 4. The second account

Create the folder, `mkdir -p ~/.config/git`, and in it the file `work` with only what changes:

```ini
[user]
	email = you@work.example.com
[core]
	sshCommand = ssh -i ~/.ssh/id_ecdsa_work -o IdentitiesOnly=yes
```

Put it in `~/.config/git/` and nowhere else: that folder is the one the container sees.

A commit is linked to an account by its email: use one that account has among its verified addresses, or its private `noreply` address.

## 5. Check, and leave the remotes alone

In any repo under `~/work`, then in one outside:

```bash
git config user.email
git config core.sshCommand
git ls-remote origin              # fails if the account can't see the repo
```

And which account each key opens:

```bash
ssh -i ~/.ssh/id_ecdsa_work -o IdentitiesOnly=yes -T git@github.com
```

The remotes keep GitHub's normal address. You will find another recipe, also in [GitHub's page](https://docs.github.com/en/account-and-profile/how-tos/account-management/managing-multiple-accounts), with an invented host in `~/.ssh/config`, `git@github-work:...`. It works for git, but don't put such an address in a Workspace: `.gitmodules` is shared with your team, who don't have your alias, and `gh` and `thecore-workspace` read the address to know which forge a repo is on.

An address with the wrong account in a repo you cloned earlier needs nothing: move the repo under `~/work`.

## 6. In the container

- **Keys and `~/.config/git`** are your machine's, read-only, at the same paths. The folders have the same paths too, so the rule of step 3 holds inside.
- **`~/.gitconfig`** is copied by VS Code, when it creates the container. After a change on your machine, rebuild. Without VS Code, write the lines of step 3 in the container's own `~/.gitconfig`.
- **The agent** is your machine's, with VS Code: [SSH keys](ssh-keys.md#5-in-the-container).

Repeat the checks of step 5 in the Workspace's terminal. If `~/.config/git` is empty there, the Workspace was made before it was shared: [update it](../maintaining/update.md) and rebuild.

If you keep your whole git configuration in `~/.config/git/config`, with no `~/.gitconfig`, the container reads it but `git config --global` can't change it there: change it on your machine.

## 7. gh with several accounts

`gh` keeps several logins, one of them **active**. In the Workspace's terminal, log in once for each account, choosing it in the browser:

```bash
gh auth login --scopes workflow
gh auth status                    # all the accounts, and the active one
```

`gh` doesn't look at the folder. Either change the active account:

```bash
gh auth switch --user <account>
```

or, better, name the account for one terminal:

```bash
export GH_TOKEN="$(gh auth token --user <account>)"
```

`gh auth switch` changes it for every terminal, every container and your machine, because they share `~/.config/gh`; `GH_TOKEN` changes nothing else. `thecore-workspace` works through `gh`, so before `new`, `add-app --new` or `add-atom --new` choose the account in one of these ways. Never write the token in a file ([Secrets](../rules/secrets.md)).

### HTTPS instead of SSH

To push over HTTPS, without keys, leave out `sshCommand` and `insteadOf` from steps 3 and 4 and end each of the two files with its own account. In `~/.config/git/work`:

```ini
[credential "https://github.com"]
	helper =
	helper = "!GH_TOKEN=$(gh auth token --user <account>) gh auth git-credential"
```

The empty `helper` drops the ones set before, VS Code's included. In `~/.gitconfig` the same block, with the personal account, goes before `includeIf`. Your machine needs `gh` too, logged in to both accounts, if you use git there.

Sources: [git's conditional includes](https://git-scm.com/docs/git-config#_conditional_includes), [OpenSSH's IdentitiesOnly](https://man.openbsd.org/ssh_config#IdentitiesOnly), [`gh auth switch`](https://cli.github.com/manual/gh_auth_switch), [gh's environment](https://cli.github.com/manual/gh_help_environment).

Back to [Prerequisites](../start/prerequisites.md#git-and-the-forge) or the [annexes](README.md).
