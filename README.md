# Home Sweet Home !["Github Actions Status Badge](https://github.com/ladislas/dotfiles/workflows/CI/badge.svg)

## About

These dotfiles and setup scripts target **macOS 27 on Apple Silicon only**.
Older macOS releases, Intel Macs and Touch Bar hardware are outside the supported scope.

I try to keep `$HOME` as clean as possible by using [XDG Base Directory Specification](https://standards.freedesktop.org/basedir-spec/basedir-spec-latest.html).

⚠️ Make sure you review the code before blindly using it.

## Install & Use

Make sure you have Xcode and/or the Command Line Tools are installed first:

```console
xcode-select --install
```

Install [Homebrew](https://brew.sh/):

```console
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
```

Clone the repo where you want, I usually do the following:

```console
mkdir -p ~/dev/ladislas
cd ~/dev/ladislas
git clone https://github.com/ladislas/dotfiles
cd dotfiles
```

or run the following (only if you are me):

```console
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/ladislas/dotfiles/main/install.sh)"
```

Then run the bootstrap process:

```console
zsh bootstrap.sh [arguments]
```

Choose one preset or one or more explicit domains. Don't mix presets with each other or with domains.
`--all` no longer applies or exports desktop state. Use `--rsync` on the main Mac or `--apps-config`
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

- `--all --computer_name=xxx` - run every domain except `--apps-config` and `--rsync`
- `--dry-run` - validate and print the ordered plan without running it
- `--force` - skip only the `--all` confirmation, not validation
- `--ci` - run `--hello --git --nvim --data --dev`. This preset does not set the `CI` environment
  variable, and setting `CI` does not select the preset.
- `--verbose` or `-v` - print `stderr` message of failed commands
- `-vv` - print `stdout` & `stderr` messages

Selected domains run once in this fixed order, regardless of argument order or repeated flags:

`--hello` → `--brew` → `--apps-install` → `--apps-config` → `--zsh` → `--git` → `--nvim` →
`--data` → `--dev` → `--macos --computer_name=xxx` → `--rsync`

> <https://github.com/ladislas/dotfiles/blob/main/bootstrap.sh>

### Recommended Order

```bash
# check if things work
zsh bootstrap.sh --hello

# then zsh + git
zsh bootstrap.sh --zsh --git

# start with brew + apps
zsh bootstrap.sh --brew --apps-install

# finally macos
zsh bootstrap.sh --macos --computer_name=xxx

# the rest is only needed if you are me
zsh bootstrap.sh --apps-config --dev --data --nvim
```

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

## Apps Settings

Apps must be launched first before syncronizing the settings. The script takes care of that but sometimes it might take a little longer or you might need to accept a dialog box.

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

### Source-of-Truth Rules

- The main machine is the source of truth for managed desktop state.
- `Library/**` tracked desktop files and directories are exported from the main machine with `--rsync`, then applied elsewhere with `--apps-config`.
- `config/dock.tsv` is the canonical Dock manifest. Do not treat `com.apple.dock.plist` as a tracked source of truth.
- `com.apple.symbolichotkeys.plist` remains part of the managed desktop export/apply flow.
- Brave Browser, Slack, iTerm and Xcode Dock entries are conditional on installation.

### Desktop safety and recovery

Use a separate terminal (not iTerm), finish edits and keep an independent backup first.
Both directions request that AppCleaner, iTerm, MacDown, Rectangle and Xcode quit and
check for exit. Apply can still launch installed apps for first-time setup. Wait for
dialogs before continuing. Do not reopen apps, edit files or run another sync concurrently.

Apply requires every inventoried source. Export requires symbolic hotkeys; missing local
app, dictionary or directory roots warn and skip. Empty, unreadable, linked or wrong-type
sources fail. A directory must have nonempty managed content. The Dock needs at least one
usable entry and every required target. List apps before folders; paths must be unique,
as must labels within each section. Export still captures whole preferences: review
changes privately before staging.

**No automatic Library pruning.** Both directions create or replace managed regular files
by content, not timestamp. Destination-only files stay, even on export. Review obsolete
files separately; move confirmed removals aside yourself. Finder metadata and excluded
Xcode state are neither synced nor backed up. Empty directories are not synchronized.
Applying the TSV still replaces Dock tiles, including ones the exporter cannot represent.

Each run that reaches backup prints a new private directory under
`~/.local/state/dotfiles-desktop/{apply,export}-<random>/`. Keep generations until verified;
they contain sensitive data. Nothing rotates them automatically.

- `Library/`: pre-copy destination files in participating roots, including extras.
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
