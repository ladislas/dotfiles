## Why

Issue #77: A successful merge can leave HEAD unchanged or update a different checkout.
Amending afterward can rewrite the wrong commit, and an implicit push can publish tags.

## What Changes

- Validate source and target before merging or publishing; never amend after merging.
- Scope lease pushes and rebases, and fail closed on missing defaults.

## Capabilities

### Modified Capabilities

- `git-config-safe-aliases`: protect merge and default-rebase shortcuts.

## Impact

Git and Worktrunk user configuration, disposable regression tests and workflow notes.
No change to global push, signing, rebase or bootstrap policy.
