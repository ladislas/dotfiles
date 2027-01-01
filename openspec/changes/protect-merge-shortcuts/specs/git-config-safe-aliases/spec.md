## ADDED Requirements

### Requirement: Safe merge shortcuts

The shortcuts SHALL reject invalid or dirty checkouts, self-merges and integrated
sources without publishing, amending or removing a worktree. Rebases SHALL leave
other branches alone. Only the intended feature branch MAY be lease-pushed.

#### Scenario: Rebase leaves no incoming commit

- **WHEN** the feature patch is already present on the target
- **THEN** the shortcut stops before push, merge and cleanup

#### Scenario: Linked merge with unrelated primary

- **WHEN** a linked feature merges into local main with staged work on another branch
- **THEN** main gets a two-parent merge and the unrelated checkout stays intact

#### Scenario: Git merge to a non-main default

- **WHEN** git mmnoff succeeds with a different gh default
- **THEN** it merges the feature into that default without pushing tags or the default

### Requirement: Explicit rebase target

Git rebdef SHALL require a successful gh lookup of a local default branch.

#### Scenario: Missing default with a configured upstream

- **WHEN** lookup fails, returns nothing or names a missing branch
- **THEN** rebdef fails without attempting rebase
