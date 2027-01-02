"""Conservative, byte-verified desktop copy in either direction."""
import json
import os
import shutil
import stat
import sys
import tempfile
from pathlib import Path

import desktop_dock as dock
import desktop_preferences as prefs

USERDATA = "Developer/Xcode/UserData"
THEMES = USERDATA + "/FontAndColorThemes"
BINDINGS = USERDATA + "/KeyBindings"
FILES = (
    "Colors/leka-logo.clr", "Colors/typo-gradients.clr",
    "Colors/typo-soft.clr", "Colors/typo-solid.clr",
    THEMES + "/(t)Noctis Azureus.xccolortheme", THEMES + "/Dusk.xccolortheme",
    BINDINGS + "/Default.idekeybindings", BINDINGS + "/Ladi.idekeybindings",
)
PREFERENCES = (prefs.HOTKEYS, prefs.ITERM, prefs.RECTANGLE, prefs.MACDOWN)
APPS = {"iTerm": prefs.ITERM, "MacDown 3000": prefs.MACDOWN,
        "Rectangle": prefs.RECTANGLE, "Xcode": USERDATA}
STOP_SCRIPT = Path(__file__).with_name("stop_desktop_apps.js")


def check(path, directory=False, writable=False):
    """Reject links, special files and inaccessible parents, even on missing paths."""
    for parent in reversed(path.parents):
        if parent.is_symlink() or (parent.exists() and not parent.is_dir()):
            raise dock.DesktopError("Unsafe desktop parent")
    if path.is_symlink():
        raise dock.DesktopError("Unexpected desktop link")
    if writable:
        parent = next(p for p in path.parents if p.exists())
        if not os.access(parent, os.W_OK | os.X_OK):
            raise dock.DesktopError("Destination not writable")
    try:
        mode = path.stat().st_mode
    except FileNotFoundError:
        return False
    expected = stat.S_ISDIR if directory else stat.S_ISREG
    if not expected(mode) or not os.access(path, os.R_OK | (os.X_OK if directory else 0)):
        raise dock.DesktopError("Unreadable or wrong-type desktop entry")
    return True


def backup_files(folder):
    # Destination-only extras are recoverable but never eligible for export.
    for child in folder.iterdir():
        if child.name == ".DS_Store" or child.name.startswith("._"):
            continue
        if child.parent.name == "FontAndColorThemes" and child.name in (
            "Default (Dark).xccolortheme", "Default (Light).xccolortheme"
        ):
            continue
        if child.is_dir():
            check(child, directory=True)
            yield from backup_files(child)
        else:
            check(child)
            yield child


def inventory(source, target, exporting, unavailable=(), warn=False):
    incoming, existing = {}, {}
    for name in (*FILES, *PREFERENCES):
        if any(name.startswith(root) for root in unavailable):
            continue
        key = Path(name)
        src, dst = source / key, target / key
        if not check(src):
            if exporting and name != prefs.HOTKEYS:
                if warn:
                    print(f"Skipping missing optional export: {name}", file=sys.stderr)
                continue
            raise dock.DesktopError(f"Missing required file: {name}")
        data = src.read_bytes()
        if not data:
            raise dock.DesktopError(f"Empty source: {name}")
        previous = dst.read_bytes() if check(dst, writable=True) else None
        if name in PREFERENCES:
            data = prefs.render(name, data, previous, exporting)
            if data is None:
                if warn:
                    print(f"No portable fields: {name}", file=sys.stderr)
                continue
        if previous is not None:
            existing[key] = previous
        incoming[key] = data
    # Preserve the recovery snapshot of extras in participating asset directories.
    for folder in ("Colors", THEMES, BINDINGS):
        if not any(key.parent == Path(folder) for key in incoming):
            continue
        if check(target / folder, directory=True):
            for path in backup_files(target / folder):
                key = path.relative_to(target)
                if key not in existing:
                    existing[key] = path.read_bytes()
    return incoming, existing


def stop_apps():
    result = dock.command("osascript", "-l", "JavaScript", str(STOP_SCRIPT), *APPS)
    if result.strip() != b"stopped":
        raise dock.DesktopError("Managed applications still running")


def installed(app):
    query = f"kMDItemContentType == 'com.apple.application-bundle' && kMDItemFSName == '{app}.app'"
    return dock.command("mdfind", query).strip() or any(
        (Path(base) / (app + ".app")).is_dir() for base in ("/Applications", "/System/Applications")
    )


def bootstrap_apps(local, unavailable):
    launch = [app for app, root in APPS.items() if root not in unavailable and not (local / root).exists()]
    for app in launch:
        dock.command("open", "-a", app)
    if launch and not os.getenv("CI"):
        if input("Wait for launch and accept setup dialogs. Ready to continue? (y/n) ").lower() != "y":
            raise dock.DesktopError("Desktop apply cancelled")


def verify(path, data):
    if path.read_bytes() != data:
        raise dock.DesktopError("Desktop content verification failed")


def replace(path, data, mode):
    path.parent.mkdir(parents=True, exist_ok=True)
    if path.exists():
        mode = path.stat().st_mode
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as out:
        temp = Path(out.name)
        try:
            out.write(data)
            out.flush()
            os.fchmod(out.fileno(), mode & 0o777)
            verify(temp, data)
            os.replace(temp, path)
        finally:
            temp.unlink(missing_ok=True)
    verify(path, data)


def sync(direction, repo):
    if os.getenv("BOOTSTRAP_HOME"):
        raise dock.DesktopError("Desktop work requires an unredirected bootstrap")
    if direction not in ("apply", "export"):
        raise dock.DesktopError("Invalid direction")
    exporting = direction == "export"
    local = Path.home().resolve() / "Library"
    tracked = repo / "Library"
    source, target = (local, tracked) if exporting else (tracked, local)
    base = local.parent / ".local/state/dotfiles-desktop"
    if base == repo or repo in base.parents or repo == local or local in repo.parents:
        raise dock.DesktopError("Unsafe desktop or backup location")
    tsv = repo / "config/dock.tsv"
    present = check(tsv, writable=exporting)
    if not exporting and not present:
        raise dock.DesktopError("Dock manifest not found")
    tools = ["defaults", "osascript", "mdfind"]
    if not exporting:
        tools.extend(["dockutil", "killall", "open"])
    for tool in tools:
        if not shutil.which(tool):
            raise dock.DesktopError(f"Missing desktop tool: {tool}")
    if not STOP_SCRIPT.is_file():
        raise dock.DesktopError("Missing application readiness script")
    check(base, directory=True, writable=True)
    original = dock.snapshot()
    text = dock.manifest(original) if exporting else tsv.read_text(encoding="utf-8")
    plan = dock.parse(text)
    unavailable = set()
    for app, root in APPS.items():
        if not installed(app):
            print(f"Skipping unavailable app: {app}", file=sys.stderr)
            unavailable.add(root)
    inventory(source, target, exporting, unavailable)
    if not exporting:
        bootstrap_apps(local, unavailable)
    stop_apps()

    # App shutdown may flush preferences. Validate again before taking originals.
    incoming, existing = inventory(source, target, exporting, unavailable, warn=True)
    if dock.parse(text) != plan or not dock.matches(original):
        raise dock.DesktopError("Dock changed during preflight; retry")
    base.mkdir(parents=True, exist_ok=True, mode=0o700)
    run = Path(tempfile.mkdtemp(prefix=direction + "-", dir=base))
    print("Desktop recovery: ~/" + str(run.relative_to(local.parent)), flush=True)
    (run / "Dock.plist").write_bytes(original)
    verify(run / "Dock.plist", original)
    for key, previous in existing.items():
        saved = run / "Library" / key
        saved.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(target / key, saved)
        verify(saved, previous)
    if exporting and present:
        shutil.copy2(tsv, run / "dock.tsv")
        verify(run / "dock.tsv", tsv.read_bytes())

    changes = {}
    for key, data in incoming.items():
        if key not in existing:
            changes[str(key)] = "create"
        elif data != existing[key]:
            changes[str(key)] = "replace"
    if exporting:
        if not present or tsv.read_bytes() != text.encode():
            changes["config/dock.tsv"] = "replace" if present else "create"
    else:
        changes["Dock"] = "rebuild"
    (run / "plan.json").write_text(json.dumps(changes, indent=2))
    stop_apps()
    with (run / "completed.jsonl").open("w", buffering=1) as log:
        for key, data in incoming.items():
            if str(key) in changes:
                if key in existing:
                    verify(target / key, (run / "Library" / key).read_bytes())
                elif check(target / key):
                    raise dock.DesktopError("Unexpected destination appeared")
                replace(target / key, data, (source / key).stat().st_mode)
                print(json.dumps(str(key)), file=log)
        for key, data in incoming.items():
            verify(target / key, data)
        if exporting:
            if "config/dock.tsv" in changes:
                if present:
                    verify(tsv, (run / "dock.tsv").read_bytes())
                elif check(tsv):
                    raise dock.DesktopError("Unexpected manifest appeared")
                replace(tsv, text.encode(), 0o644)
                print('"config/dock.tsv"', file=log)
            verify(tsv, text.encode())
        else:
            dock.apply(plan, original)
            print('"Dock"', file=log)
    return run


if __name__ == "__main__":
    try:
        sync(sys.argv[1], Path(sys.argv[2]).resolve())
    except dock.DesktopError as error:
        sys.exit(str(error))
    except Exception:
        sys.exit("Desktop sync failed; inspect any printed recovery directory")
