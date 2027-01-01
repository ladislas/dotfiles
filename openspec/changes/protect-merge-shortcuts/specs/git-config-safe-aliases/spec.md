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

### Requirement: Lease the original remote feature tip

Before pulling or rebasing, both mmnoff shortcuts SHALL query the selected
push destination and require any existing feature tip to be an ancestor of
the original local feature. They SHALL fail closed on lookup failure or
multiple push URLs and use an explicit lease independent of tracking refs.

#### Scenario: Another clone published unintegrated work

- **WHEN** the remote tip is unknown or fetched but not integrated
- **THEN** the shortcut stops before rewriting or publishing the feature

#### Scenario: Concurrent publication

- **WHEN** another clone advances the feature while a pull, rebase or hook refreshes tracking refs
- **THEN** the original OID lease protects the other clone's tip and stops merge and cleanup

#### Scenario: Legitimate rebase or first publication

- **WHEN** the original tip was integrated or the remote branch was absent
- **THEN** publication may replace only that exact tip or create only a still-absent branch

### Requirement: Explicit rebase target

Git rebdef SHALL require a successful gh lookup of a local default branch.

#### Scenario: Missing default with a configured upstream

- **WHEN** lookup fails, returns nothing or names a missing branch
- **THEN** rebdef fails without attempting rebase
