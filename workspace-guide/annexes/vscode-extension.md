# The VS Code extension by hand

The Thecore extension puts `thecore-workspace` and the generators in the editor's menus. **In a Workspace opened with VS Code you have it already:** the container's definition lists it, and VS Code installs its latest version when it creates the container. Check with [the installed version](#check-the-installed-version) before you do anything.

Install it by hand when:

- your editor doesn't read that list, or its marketplace doesn't have the extension;
- you want another version, or the newest one before your marketplace has it;
- the machine can't reach a marketplace;
- you work on a host app opened on its own, outside a Workspace.

It is one extension, with the ID `gabrieletassoni.thecore`, published in three places:

| Where | Used by | Published |
| --- | --- | --- |
| [Visual Studio Marketplace](https://marketplace.visualstudio.com/items?itemName=GabrieleTassoni.thecore) | VS Code | by hand after each release, so it can be some days behind |
| [Open VSX](https://open-vsx.org/extension/gabrieletassoni/thecore) | editors made from VS Code's source, such as VSCodium | by the release's pipeline |
| [GitHub releases](https://github.com/gabrieletassoni/thecore_code_extension/releases) | anybody, as a `.vsix` file | by the release's pipeline |

## On which side

The extension works on the project's files and runs its tools, so it goes **in the container**, next to them. Installed on your machine only, it shows as disabled while you are in a container.

So open the Workspace [in its container](../start/open-a-workspace.md) first, and work in that window. The Extensions view has a list for the machine, **Local - Installed**, and one for the container, **Dev Container**: the extension belongs in the second. On your machine, install it only to use it on folders you open without a container.

## From the Extensions view

1. Open the Extensions view (`Ctrl+Shift+X`, on macOS `Cmd+Shift+X`).
2. Search `@id:gabrieletassoni.thecore`.
3. **Install**, or **Install in Dev Container**. For an older version, right-click it and choose **Install Another Version**.

## From the command line

In the **editor's own terminal**, in the Workspace's window, `code` installs in the container:

```bash
code --install-extension gabrieletassoni.thecore
code --install-extension gabrieletassoni.thecore@<version>   # a version you choose
```

The same command in a terminal of your machine installs on your machine. Other editors have their own command instead of `code`, `codium` for VSCodium.

## From a .vsix file

1. Download the file, with one of:

   ```bash
   gh release download -R gabrieletassoni/thecore_code_extension --pattern '*.vsix'   # the latest release
   npx ovsx get gabrieletassoni.thecore -o thecore.vsix                               # from Open VSX
   ```

   or with the browser, from the pages in the table above. In the Workspace's terminal both commands are ready to use; `gh` wants you [logged in](../start/open-a-workspace.md#3-log-in-once).
2. Install it, in the editor's own terminal:

   ```bash
   code --install-extension ./thecore-<version>.vsix
   ```

   or, from the command palette, **Extensions: Install from VSIX...**.
3. Run **Developer: Reload Window**, if the editor asks.

Delete the file afterwards, or keep it out of the repo.

## Update it

- **From a marketplace,** the editor updates it by itself, by default some hours after a new version is out. To do it now: **Extensions: Check for Extension Updates**, then **Update**.
- **From a `.vsix`,** it doesn't: automatic updates are off for an extension installed that way. Install the next file over it, or turn on **Auto Update** with a right-click on the extension.
- **Rebuilding the container** starts again from the list: you get the marketplace's latest version, and a version installed by hand is gone.

## Check the installed version

In the editor's own terminal, in the Workspace's window:

```bash
code --list-extensions --show-versions | grep -i thecore
```

Or select it in the Extensions view: the version is next to its name. **Developer: Show Running Extensions** tells whether it runs on your machine or in the container.

## Other editors

The container's definition is written for VS Code, and Microsoft's Dev Containers extension is not on Open VSX. In another editor, use its own support for dev containers, if it has one, or keep the editor on your machine and [open the container with the Dev Containers CLI](../start/open-a-workspace.md#1-open-it). Without the extension you lose no function: everything it does is a command, `thecore-workspace` or a generator, in the [reference](../reference/README.md).

Sources: [VS Code's Extension Marketplace](https://code.visualstudio.com/docs/configure/extensions/extension-marketplace), [its command line](https://code.visualstudio.com/docs/configure/command-line#_working-with-extensions), [extensions in a container](https://code.visualstudio.com/docs/devcontainers/containers#_managing-extensions).

Back to [Open a Workspace](../start/open-a-workspace.md#2-what-is-inside) or the [annexes](README.md).
