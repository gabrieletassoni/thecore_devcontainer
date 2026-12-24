# SSH keys

You need a key only if your git remotes are SSH addresses (`git@<forge host>:...`), or if you prefer SSH to a login in the browser. With HTTPS addresses, [logging in once](../start/open-a-workspace.md#3-log-in-once) is enough.

Create the key on your machine, never in the container. On Windows, your machine is the WSL distribution: run every command there. If you have several GitHub accounts, read this page and then [Several GitHub accounts](github-accounts.md).

## 1. Create a key

See whether you already have one: `ls ~/.ssh/*.pub`. If not:

```bash
ssh-keygen -t ecdsa -b 384 -C "work-laptop"
```

- **File:** press Enter to accept `~/.ssh/id_ecdsa`.
- **Passphrase:** always give one. Whoever copies the file can't use it without. The agent of step 2 remembers it for you.
- **`-C`** is a label to recognise the key later: name the machine. It is public, so no email address.

One key for each machine: don't copy it to another one. If you lose the machine, you remove that key alone.

**Which type.** ECDSA P-384 is what GitHub's documentation gives for new keys, and what OpenSSH is moving to as its default, since December 2026. GitLab accepts it too, although its page still prefers Ed25519. A key of type Ed25519 that you already have is fine on both: keep it, and write `id_ed25519` where this page says `id_ecdsa`. Replace an RSA key shorter than 3072 bits, which GitHub no longer accepts for new keys, and any DSA key.

## 2. Load it in the agent

The agent keeps the key unlocked until you log out, so you type the passphrase once. The container needs it too (step 5).

```bash
ssh-add -l
```

A list, or `The agent has no identities`, means that an agent is running. `Could not open a connection to your authentication agent` means that none is.

### Linux

Desktops start an agent for you. Load the key, once after each login:

```bash
ssh-add ~/.ssh/id_ecdsa
```

If no agent is running, do as in WSL.

### WSL

WSL starts no agent. Add these lines at the end of `~/.profile` (with zsh, `~/.zprofile`):

```bash
export SSH_AUTH_SOCK="$HOME/.ssh/agent.sock"
ssh-add -l > /dev/null 2>&1
if [ $? -eq 2 ]; then
  rm -f "$SSH_AUTH_SOCK"
  ssh-agent -a "$SSH_AUTH_SOCK" > /dev/null
fi
```

They start one agent, the same for every terminal and for VS Code. If you have a `~/.bash_profile`, put them there: bash then ignores `~/.profile`. Close VS Code and the distribution's windows, open them again, and load the key as in Linux.

### macOS

An agent is always running, and the keychain can keep the passphrase:

```bash
ssh-add --apple-use-keychain ~/.ssh/id_ecdsa
```

To have it loaded by itself after a restart, put this in `~/.ssh/config`:

```
IgnoreUnknown UseKeychain

Host *
  AddKeysToAgent yes
  UseKeychain yes
```

Don't leave out the first line. The container reads the same file, only macOS knows `UseKeychain`, and without it every SSH command in the container stops with `Bad configuration option: usekeychain`.

## 3. Add it to the forge

Copy the **public** key, the file that ends in `.pub`. The other one never leaves your machine ([Secrets](../rules/secrets.md)).

```bash
cat ~/.ssh/id_ecdsa.pub
```

- **GitHub:** your picture > **Settings** > **SSH and GPG keys** > **New SSH key**, type **Authentication Key**. [GitHub's page](https://docs.github.com/en/authentication/connecting-to-github-with-ssh/adding-a-new-ssh-key-to-your-github-account).
- **GitLab:** your picture > **Edit profile** > **Access** > **SSH keys** > **Add new key**. Leave an expiry date: GitLab warns you a week before. [GitLab's page](https://docs.gitlab.com/user/ssh/#add-an-ssh-key-to-your-gitlab-account).

## 4. Test it, from your machine

```bash
ssh -T git@github.com             # GitHub
ssh -T git@<gitlab host>          # GitLab
```

The first time, SSH shows the server's fingerprint and asks whether to go on. Compare it before you answer `yes`: with [GitHub's](https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/githubs-ssh-key-fingerprints), with [gitlab.com's](https://docs.gitlab.com/user/gitlab_com/#ssh-host-keys-fingerprints), or, for a GitLab of your own, with the page `/help/instance_configuration` of its site.

Then the forge greets you by name. On GitHub the message adds that it `does not provide shell access`: that is right.

Do this on your machine **before** using the key in the container, which can read the list of known servers but not add to it.

To use SSH for repos whose address is HTTPS, as those `thecore-workspace` creates, tell git once, on your machine:

```bash
git config --global url."git@<forge host>:".insteadOf "https://<forge host>/"
```

## 5. In the container

The container has your `~/.ssh`, read-only: the keys, `config` and the known servers. What it needs besides is the agent.

**With VS Code** there is nothing to do: it passes your machine's agent to the container. Check it in the Workspace's terminal:

```bash
ssh-add -l                        # the same keys as on your machine
ssh -T git@<forge host>
```

If the list is empty or there is no agent, load the key on your machine (step 2), then close VS Code and open the Workspace again. Don't skip this: with a passphrase and no agent, VS Code's own **Sync** and **Pull** buttons can hang, waiting for a question you don't see.

**Without VS Code,** with the Dev Containers CLI, nothing passes the agent. Start one in the container's terminal, for that terminal:

```bash
eval "$(ssh-agent -s)"
ssh-add ~/.ssh/id_ecdsa
```

Nor does anything copy your `~/.gitconfig`: run in the container too the `insteadOf` line of step 4, if you use it, with the lines of [Let git push](../start/open-a-workspace.md#4-let-git-push).

## If it doesn't work

- `Host key verification failed`, or `Failed to add the host to the list of known hosts`: the server is new. Do step 4 on your machine.
- `update_known_hosts: ... Read-only file system`: harmless, the server announced a new key of its own. Connect once from your machine and it stops.
- `Permission denied (publickey)`: the agent has no key, or the forge doesn't know it. Compare `ssh-add -l` with the fingerprints on the forge's page. `ssh -vT git@<forge host>` shows which keys were offered.
- **A lost or stolen machine:** remove its key on the forge, at the page of step 3. A passphrase gives you time, not safety.

Back to [Prerequisites](../start/prerequisites.md#git-and-the-forge), [Clone a Workspace](../start/clone-a-workspace.md) or the [annexes](README.md).
