"""Conservative, byte-verified desktop copy in either direction."""
import json
import os
import shutil
import stat
import sys
import tempfile
from pathlib import Path

import desktop_dock as dock

HOTKEYS = "Preferences/com.apple.symbolichotkeys.plist"
FILES = (
    "Preferences/com.apple.dt.Xcode.plist",
    HOTKEYS,
    "Preferences/com.googlecode.iterm2.plist",
    "Preferences/com.knollsoft.Rectangle.plist",
    "Preferences/com.uranusjr.macdown.plist",
    "Preferences/net.freemacsoft.AppCleaner-SmartDelete.plist",
    "Preferences/net.freemacsoft.AppCleaner.plist",
    "Spelling/LocalDictionary",
)
USERDATA = "Developer/Xcode/UserData"
DIRS = ("Colors", USERDATA, "Services")
EXCLUDED = {
    "Capabilities", "CoverageReport.xcstate", "IB Support", "IB%20Support",
    "IDEDocumentationWindow.xcuserstate", "IDEEditorInteractivityHistory",
    "IDEPreferencesController.xcuserstate", "Previews", "Provisioning Profiles",
    "TestReportState.xcstate", "XcodeCloud",
}
THEMES = {"Default (Dark).xccolortheme", "Default (Light).xccolortheme"}
APPS = {"AppCleaner": FILES[6], "iTerm": FILES[2], "MacDown": FILES[4],
        "Rectangle": FILES[3], "Xcode": FILES[0]}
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


def files(directory, xcode):
    for child in directory.iterdir():
        if child.name == ".DS_Store" or child.name.startswith("._"):
            continue
        if xcode and (child.name in EXCLUDED or
                      (child.parent.name == "FontAndColorThemes" and child.name in THEMES)):
            continue
        if child.is_dir():
            check(child, directory=True)
            yield from files(child, xcode)
        else:
            check(child)
            yield child


def inventory(source, target, exporting, warn=False):
    incoming, existing = {}, {}
    for name in (*FILES, *DIRS):
        directory = name in DIRS
        src, dst = source / name, target / name
        if not check(src, directory):
            if exporting and name != HOTKEYS:
                if warn:
                    print(f"Skipping missing optional export root: {name}", file=sys.stderr)
                continue
            raise dock.DesktopError(f"Missing required root: {name}")
        entries = list(files(src, name == USERDATA)) if directory else [src]
        if not entries or not any(p.stat().st_size for p in entries):
            raise dock.DesktopError(f"Empty source: {name}")
        if check(dst, directory, writable=True):
            for path in files(dst, name == USERDATA) if directory else [dst]:
                existing[path.relative_to(target)] = path
        for path in entries:
            key = path.relative_to(source)
            if check(target / key, writable=True) and key not in existing:
                raise dock.DesktopError("Ambiguous destination name")
            with path.open("rb") as stream:
                stream.read(1)
            incoming[key] = path
    return incoming, existing


def stop_apps():
    result = dock.command("osascript", "-l", "JavaScript", str(STOP_SCRIPT), *APPS)
    if result.strip() != b"stopped":
        raise dock.DesktopError("Managed applications still running")


def bootstrap_apps(local):
    launch = []
    for app, root in APPS.items():
        if not (local / root).exists() or (app == "Xcode" and not (local / USERDATA).exists()):
            query = f"kMDItemContentType == 'com.apple.application-bundle' && kMDItemFSName == '{app}.app'"
            if dock.command("mdfind", query).strip() or any(
                (Path(base) / (app + ".app")).is_dir() for base in ("/Applications", "/System/Applications")
            ):
                launch.append(app)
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
    tools = ["defaults", "osascript"]
    if not exporting:
        tools.extend(["dockutil", "killall", "open", "mdfind"])
    for tool in tools:
        if not shutil.which(tool):
            raise dock.DesktopError(f"Missing desktop tool: {tool}")
    if not STOP_SCRIPT.is_file():
        raise dock.DesktopError("Missing application readiness script")
    check(base, directory=True, writable=True)
    original = dock.snapshot()
    text = dock.manifest(original) if exporting else tsv.read_text(encoding="utf-8")
    plan = dock.parse(text)
    inventory(source, target, exporting)
    if not exporting:
        bootstrap_apps(local)
    stop_apps()

    # App shutdown may flush preferences. Validate again before taking originals.
    incoming, existing = inventory(source, target, exporting, warn=True)
    if dock.parse(text) != plan or not dock.matches(original):
        raise dock.DesktopError("Dock changed during preflight; retry")
    base.mkdir(parents=True, exist_ok=True, mode=0o700)
    run = Path(tempfile.mkdtemp(prefix=direction + "-", dir=base))
    print("Desktop recovery: ~/" + str(run.relative_to(local.parent)), flush=True)
    (run / "Dock.plist").write_bytes(original)
    verify(run / "Dock.plist", original)
    for key, path in existing.items():
        saved = run / "Library" / key
        saved.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(path, saved)
        verify(saved, path.read_bytes())
    if exporting and present:
        shutil.copy2(tsv, run / "dock.tsv")
        verify(run / "dock.tsv", tsv.read_bytes())

    changes = {}
    for key, path in incoming.items():
        if key not in existing:
            changes[str(key)] = "create"
        elif path.read_bytes() != existing[key].read_bytes():
            changes[str(key)] = "replace"
    if exporting:
        if not present or tsv.read_bytes() != text.encode():
            changes["config/dock.tsv"] = "replace" if present else "create"
    else:
        changes["Dock"] = "rebuild"
    (run / "plan.json").write_text(json.dumps(changes, indent=2))
    stop_apps()
    with (run / "completed.jsonl").open("w", buffering=1) as log:
        for key, path in incoming.items():
            if str(key) in changes:
                if key in existing:
                    verify(target / key, (run / "Library" / key).read_bytes())
                elif check(target / key):
                    raise dock.DesktopError("Unexpected destination appeared")
                replace(target / key, path.read_bytes(), path.stat().st_mode)
                print(json.dumps(str(key)), file=log)
        for key, path in incoming.items():
            verify(target / key, path.read_bytes())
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
