# Latest Rails

- **Every host app is on the latest Rails.** The latest stable Rails release supported by the Thecore major is the only Rails a host app runs.
- **Adopted Workspace-wide.** A new Rails, like any best practice, is adopted in one sweep across the Workspace, one merge request per host app and ATOM, batched ([Batched releases](batched-releases.md)), never one app at a time months apart.
- **Ruby and Rails never float.** The dev image, the ATOM CI line and the host apps pin the same Ruby patch and the same Rails version, and they move together.
- **New apps** are generated on the latest stable Rails.
- A host app that cannot move yet records why in an ADR in its `docs/adr/`, with the ticket that will move it.
