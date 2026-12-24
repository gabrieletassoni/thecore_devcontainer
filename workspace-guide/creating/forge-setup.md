# What the forge gets

`thecore-workspace new --owner`, `add-app --new` and `add-atom --new` create the repo on the forge and set it up, through `gh` or `glab` and your login. With several GitHub accounts, [choose the one to use](../annexes/github-accounts.md#7-gh-with-several-accounts) first. You have nothing to click afterwards; this page is to know what was done, and to do the same by hand for an old repo.

## Where the repo goes

The first of these that is there:

1. the options: `--forge github` or `--forge gitlab` with `--owner <account, organisation or group>`, or `--owner` alone with the full URL. A GitLab group without URL is looked for on `$GITLAB_HOST`, or gitlab.com;
2. the `URL:` line of the Forge section of your [WORKSPACE.md](../../../WORKSPACE.md);
3. the place of the umbrella's own repo.

## What is set

| | GitHub | GitLab |
| --- | --- | --- |
| Visibility | private, or public with `--public` | the same |
| Default branch | `release/N` | the same |
| Changes to `release/N` | through pull requests only, no approval needed, every CI job green | through merge requests only, no approval needed, pipeline green |
| Force push to `release/N`, deleting it | forbidden to everybody | the same |
| Stable tags, `X.Y.Z` | created by Maintainers and admins only, never moved or deleted | created by Maintainers only |
| Candidate tags, `X.Y.Z-rc.N` | free | created by Maintainers only: GitLab can't tell them apart |
| Secrets | secret scanning and push protection on | found by the pipeline |

The umbrella differs in one thing: its Maintainers may also push to `release/N` directly, because `thecore-workspace sync` does, and it has no CI.

The reasons are in [Branching and tags](../rules/branching-and-tags.md) and [Secrets](../rules/secrets.md).

## Private repos on GitHub

Two of these settings depend on the plan of the account that owns the repo:

- **The protections:** the free plan has none for private repos, so the command stops there and says that the repo is not complete. Use a paid plan, a public repo, or GitLab.
- **Secret scanning:** it needs GitHub Secret Protection. Without it you get a warning, and everything else is done.

## What is left to you

- the CI secrets: the gem server's key for an ATOM, the deployment's for an app;
- who has access, and with which role. Someone must be a Maintainer, or nobody can create stable tags.

Back to [Creating](README.md).
