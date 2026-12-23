# PROTOTYPE #86, throwaway: alternative Gemfile for linking local ATOMs

Question: how does a host app use the Workspace's local ATOM checkouts without touching its
real `Gemfile`/`Gemfile.lock`? (a) a `Gemfile.workspace` that evaluates the real Gemfile and
overrides the linked gems' sources, or (b) a rewritten copy of the real Gemfile.

Run (needs docker and the dev image `gabrieletassoni/vscode-devcontainers-thecore:3`):

    bash prototype-86-workspace-gemfile/run.sh

Layout: `atoms/atom_a`, `atoms/atom_b` (atom_b depends on atom_a; local checkouts are 1.0.1,
"local"), `apps/host` (a minimal Rails app whose Gemfile names only atom_b, inside a private
source block). The published 1.0.0 gems are built into a `file://` gem source, `gemserver/`.
