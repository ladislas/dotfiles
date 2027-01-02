# Home Sweet Home !["Github Actions Status Badge](https://github.com/ladislas/dotfiles/workflows/CI/badge.svg)

## About

These dotfiles and setup scripts target **macOS 27 on Apple Silicon only**.
Older macOS releases, Intel Macs and Touch Bar hardware are outside the supported scope.

I try to keep `$HOME` as clean as possible by using [XDG Base Directory Specification](https://standards.freedesktop.org/basedir-spec/basedir-spec-latest.html).

⚠️ Make sure you review the code before blindly using it.

## Install & Use

Install Xcode or the Command Line Tools first (`xcode-select --install`). Wait for installation
to finish and check `git --version`. Prefer a manual clone:

```console
mkdir -p ~/dev/ladislas
git clone https://github.com/ladislas/dotfiles ~/dev/ladislas/dotfiles
cd ~/dev/ladislas/dotfiles
```

Stop on failure. If the destination already exists, inspect it before reusing or moving it.
The optional shortcut below only clones. It returns Git's failure status and runs in a child
shell, so **your working directory does not change**. After success, run the same `cd` as above.

```console
script="$(curl -fsSL https://raw.githubusercontent.com/ladislas/dotfiles/main/install.sh)" && /bin/zsh -f -c "$script"
```

If `/opt/homebrew/bin/brew` is missing, follow the [Homebrew installation instructions](https://brew.sh/).
For an existing or fresh installation, put it on PATH in **this** terminal:

```console
eval "$(/opt/homebrew/bin/brew shellenv)"
brew --prefix
```

Expect `/opt/homebrew`. Bootstrap also checks that prefix before attempting an install for
`--brew`, `--apps-install` or `--apps-config`. Those domains require `gls` from coreutils.

Choose one preset or one or more explicit domains. Don't mix presets with each other or with domains.
`--all` doesn't change the login shell or apply or export desktop state. Use `--rsync` on the main Mac or `--apps-config`
on the receiving Mac, never both in one run. See the [desktop workflow](#desktop-state-workflow).

Use `zsh bootstrap.sh --dry-run --all --computer_name=example` to validate the selection and print
the ordered domains. Preview exits before confirmation, temporary files, directory creation, Homebrew
discovery, sudo or setup. It does not check whether individual commands will succeed.

Bootstrap exits 0 after a valid preview or if you decline the `--all` prompt. Invalid selections and
failed sudo authorization exit 1. `BOOTSTRAP_HOME` redirects selected paths; it does not isolate a
real run. Check the [runtime limits](scripts/bootstrap-runtime.md#validation-limits) before retrying.

## Local Tooling

This repository also defines repo-local tooling for docs and workflow validation.

```console
mise trust
mise install
mise run hooks
mise run lint
```

- `mise trust` marks the repo-local mise configuration as trusted on your machine
- `mise install` installs the pinned local tools used by this repo
- `mise run hooks` installs git hooks through `hk`
- `mise run lint` runs the Markdown and YAML checks used locally and in CI
- `mise run lint:fix` applies autofixable Markdown changes
- `mise run bootstrap:validate` runs the same offline Bash validator as CI. Use a disposable checkout
  and home with isolated tool settings and `gh` installed. See [validation limits](scripts/bootstrap-runtime.md#validation-limits).

CI separately checks links and original backup bytes twice in a GitHub-hosted runner's real home,
with and without `gls` on the fixture PATH. **Never run that job on your Mac.** It tests the zsh
links, not package installation or login-shell changes. Check the logged `sw_vers` and `uname -m`:
a pass on another image is fixture evidence, not verification on macOS 27 Apple Silicon.

Available arguments are:

- `--all --computer_name=xxx` - run every domain except `--login-shell`, `--apps-config` and `--rsync`
- `--dry-run` - validate and print the ordered plan without running it
- `--force` - skip only the `--all` confirmation, not validation
- `--ci` - run `--hello --git --nvim --data --dev`. This preset does not set the `CI` environment
  variable, and setting `CI` does not select the preset.
- `--verbose` or `-v` - also show captured output for optional failures
- `-vv` - also show captured output for successful commands

Fatal errors stop setup and show diagnostics at every level. Optional failures appear in
the warning summary and do not by themselves make bootstrap exit nonzero.

Selected domains run once in this fixed order, regardless of argument order or repeated flags:

`--hello` → `--brew` → `--apps-install` → `--apps-config` → `--zsh` → `--login-shell` → `--git` →
`--nvim` → `--data` → `--dev` → `--macos --computer_name=xxx` → `--rsync`

> <https://github.com/ladislas/dotfiles/blob/main/bootstrap.sh>

### Recommended Order

Review the package scripts before running them. Run one step at a time; stop on errors and
check warnings before continuing. For an existing installation, read the
[Git and Zsh migration notes](#local-git-and-zsh-configuration) first.

```bash
/bin/zsh -f bootstrap.sh --hello
/bin/zsh -f bootstrap.sh --brew
gls --version
/opt/homebrew/bin/zsh --version
/bin/zsh -f bootstrap.sh --zsh --git

# Optional: select Homebrew zsh for future logins. Neither preset does this.
/bin/zsh -f bootstrap.sh --login-shell

# Choose only the remaining domains you need.
/bin/zsh -f bootstrap.sh --apps-install
/bin/zsh -f bootstrap.sh --macos --computer_name=xxx
/bin/zsh -f bootstrap.sh --dev --data --nvim
```

For desktop state, use the separate [desktop workflow](#desktop-state-workflow).

### Recovering a partial setup

- If a required tool is missing, check `brew --prefix` and PATH first. Repair the missing
  tool (for example, `brew install zsh`) and verify its executable before retrying.
- `--zsh` installs configuration without sudo or account changes. `--login-shell` separately
  checks the executable, its exact line in `/etc/shells` and the account's `UserShell`.
  Only registration needs sudo. After a failed change, check
  `dscl . -read "/Users/$(id -un)" UserShell`, then retry just `--login-shell`.
  Registration alone is not selection. Start a new login session to use the new shell.
- `--nvim` clones recursively into a temporary sibling of
  `${XDG_CONFIG_HOME:-$HOME/.config}/nvim`. After a failed clone, fix the reported error and
  retry `--nvim`. After interruption, inspect any leftover `.nvim.*` directory first.
  Existing directories (including links to directories) are skipped **without verification**.
  Files and broken links stop setup. Inspect and back up any existing entry, including
  partial checkouts from older versions. Repair it yourself or move it aside before retrying;
  bootstrap never resets an existing checkout.
- A failed domain does not undo earlier steps. Restore a missing script from the intended
  checkout before retrying. For Dock failures, check the reported operation and restoration
  status and follow the [desktop recovery instructions](#desktop-state-workflow).

## Brew casks/formulae

I've removed some of the heavy casks & formulae from the script as they were taking way too much time...

To instatll them, run the following:

```bash
# swiftlint needs xcode installed
brew install swiftlint

# mandatory for signing commits — also provides pinentry-mac for Keychain passphrase storage
brew install --no-quarantine gpg-suite-no-mail

# Formulae
brew install imagemagick

# Casks
brew install --no-quarantine adoptopenjdk
brew install --no-quarantine mactex-no-gui
```

## Local Git and Zsh configuration

Before upgrading, back up your Git and shell files privately, including ignored files.
Inspect pending edits to `git/config` and `zsh/local.zsh` before updating the checkout:
save any machine-only Git settings separately and resolve tracked edits yourself.
Do not use `git config --global` while the old Git directory link is still in place.

- Run `zsh bootstrap.sh --git`. Under `${XDG_CONFIG_HOME:-$HOME/.config}/git`, the old
  link to this checkout is backed up and replaced by a real directory. A real existing
  config gets a private backup and keeps its settings after the new include. The
  include reads shared identity, signing defaults, aliases, policy and credential
  helpers via `dotfiles.inc`. The shortcut script, ignore and attributes files are
  linked individually; existing local ignore and attributes files take priority.
  Git reads `~/.gitconfig` last. Keep local overrides there or after the include;
  leave the managed header first. Verify the files and effective signing settings
  privately before committing. Keys and passphrases are not installed.
- Run `zsh bootstrap.sh --zsh` to install shell configuration only.
  The shared directory remains linked. Edit `${XDG_CONFIG_HOME:-$HOME/.config}/zsh-local/local.zsh`,
  not the link. Bootstrap copies a regular legacy `zsh/local.zsh` there only if absent.
  An explicit `ZSH_LOCAL_RC` wins, even when its file is missing. Otherwise only the
  new file or, if absent, the ignored legacy fallback is sourced. After verifying
  a new shell, move any leftover legacy copy outside the checkout privately.
- Stop on unexpected links, conflicting files or interrupted setup. Inspect the
  [bootstrap backups](scripts/bootstrap-runtime.md#recovering-a-bootstrap-link) before
  retrying. Backups of a link preserve the link, not an independent copy of its target.

## App Switcher Display

To keep the app switcher (`⌘Tab`) on the Dock's display instead of following the active window:

```sh
defaults write com.apple.dock appswitcher-dock-display -bool true && killall Dock
```

Keep the Dock on the main display to show the app switcher there. This is a manual setting; the bootstrap does not apply it.

## Desktop State Workflow

Back up local state independently before syncing. Both directions can replace managed files
but keep destination-only Library files and save a separate recovery copy for each run.
Run only the direction for this Mac:

1. Make desktop preference and Dock changes on the main machine.
2. Run `zsh bootstrap.sh --rsync` on the main machine to export the managed desktop roots back into the repo.
3. Review and commit the resulting `Library/**` updates plus `config/dock.tsv`.
4. Run `zsh bootstrap.sh --apps-config` on another machine to apply the managed desktop state and Dock manifest.
5. Run `zsh bootstrap.sh --macos --computer_name=<name>` to apply the explicit macOS defaults and stable machine name.

### Dynamic iTerm badges

For a reviewed profile, sync keeps a single optional text reference such as
`\(user.status?)` and direct color references such as `user.tint` for the base,
light and dark badge colors. It also keeps the badge font, maximum width and
height, and top and right margins. The session supplies the values. Without a
producer the optional text should be empty.

To capture an already configured profile, follow the safety steps below and run
`zsh bootstrap.sh --rsync` once on the main Mac. Privately review the decoded
iTerm plist for the expected references and layout, review the rest of the export,
then commit only the reviewed changes. On the other Mac, pull that commit before
running `zsh bootstrap.sh --apps-config`. Check the badge in a new session before
and after the producer sets the variables.

### Source-of-Truth Rules

- The main machine is the source of truth for managed desktop state.
- Only the four named color palettes, two Xcode themes and two keybinding files in
  `scripts/desktop_state.py` are managed as whole files. No directory discovery.
- `scripts/desktop_preferences.py` selects symbolic hotkeys, iTerm appearance, fonts,
  colors and restricted shortcuts, Rectangle window preferences and shortcuts, and
  MacDown 3000 editor and rendering settings. No legacy MacDown import. Install
  MacDown 3000 separately if needed. Xcode preferences, other UserData, AppCleaner,
  spelling data and Services stay local; sync never removes installed workflows.
- Apply merges selected fields, matching iTerm profiles by GUID and preserving
  other profiles and nested local settings. Export uses the reviewed profile IDs
  and names already in the tracked file, not newly discovered profiles or renames.
  Restore the reviewed roster from Git before exporting if the file is lost.
- Review additions explicitly. Inspect decoded plists privately with `plutil -p`,
  check profile and shortcut contents, new Dock paths and `git status --short`,
  then stage only reviewed files. Export never stages anything. Keep personal
  values and recovery snapshots out of commits, logs and issue discussions.
- `config/dock.tsv` is the canonical Dock manifest. Do not treat `com.apple.dock.plist` as a tracked source of truth.
- Brave Browser, Slack, iTerm and Xcode Dock entries are conditional on installation.

### Desktop safety and recovery

Use a separate terminal (not iTerm), finish edits and keep an independent backup first.
Both directions request that iTerm, MacDown 3000, Rectangle and Xcode quit and
check for exit. Apply can still launch installed apps for first-time setup. Wait for
dialogs before continuing. Do not reopen apps, edit files or run another sync concurrently.

Unavailable apps are skipped. Apply requires each participating source. Export requires
symbolic hotkeys; other missing local files warn and skip. Empty, unreadable, linked or
wrong-type sources fail. An optional plist without selected fields is skipped.
The Dock needs at least one usable entry and every required target. List apps before
folders; paths must be unique, as must labels within each section.

**No automatic Library pruning.** Both directions create or replace managed regular files
by content, not timestamp. Destination-only files stay, even on export. Review obsolete
files separately; move confirmed removals aside yourself. Finder metadata and excluded
Xcode state are neither synced nor backed up. Empty directories are not synchronized.
Applying the TSV still replaces Dock tiles, including ones the exporter cannot represent.

Each run that reaches backup prints a new private directory under
`~/.local/state/dotfiles-desktop/{apply,export}-<random>/`. Keep generations until verified;
they contain sensitive data. Nothing rotates them automatically.

- `Library/`: pre-copy destination files, including extras in participating asset folders.
- `Dock.plist`: previous full Dock domain, not a tracked source. Export also saves an
  existing destination manifest as `dock.tsv`.
- `plan.json`: intended creates, replacements and Dock work. Without a complete plan,
  the snapshot may be incomplete. `completed.jsonl` records verified steps; a crash
  can leave the last replacement unlogged.

**Recovery drill:** stop, preserve the current state separately and choose the generation
from *before* the unwanted change. Do not rerun to recover. Quit managed apps. Set
`run` to that printed directory and `dest` to `$HOME/Library` for apply or the checkout's
`Library` for export. Inspect the plan privately. For each affected relative file
`rel`, check the destination and parents are not links, then restore and verify:

```sh
mkdir -p "$(dirname "$dest/$rel")" &&
  cp -p "$run/Library/$rel" "$dest/$rel" &&
  cmp "$run/Library/$rel" "$dest/$rel"
```

Move confirmed new files aside rather than deleting them. For export, restore and compare
`dock.tsv` against `config/dock.tsv` the same way. Do not mirror the snapshot with delete.

If Dock reconstruction fails, apply attempts to import and verify the original domain.
After interruption or failed restoration, keep the backup. To restore manually on the same
Mac, first save newer changes, then run:

```sh
defaults import com.apple.dock "$run/Dock.plist" &&
  killall Dock &&
  defaults export com.apple.dock - > "$run/recheck.plist" &&
  /usr/bin/python3 -c 'import plistlib,sys; a,b=sys.argv[1:]; sys.exit(plistlib.load(open(a,"rb")) != plistlib.load(open(b,"rb")))' "$run/Dock.plist" "$run/recheck.plist"
```

Check the visible Dock too. If comparison fails, stop and investigate privately.
Only individual file replacements are atomic. Library changes are not rolled back
automatically. Verification covers bytes and persisted Dock state, not preference caches,
UI refresh, ACLs or all filesystem metadata. App setup/quit can itself write state before
the snapshot. Use the independent backup for that or for lost generations.
