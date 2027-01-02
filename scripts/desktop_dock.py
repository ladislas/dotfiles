"""The TSV is canonical. A full Dock domain is only a private recovery copy."""
import plistlib
import re
import subprocess
import unicodedata
from pathlib import Path
from urllib.parse import unquote

HEADER = "section\ttype\tcondition\tpath\tarrangement\tdisplayas\tshowas"
OPTIONAL_APPS = {
    "/Applications/Brave Browser.app",
    "/Applications/Slack.app",
    "/Applications/iTerm.app",
    "/Applications/Xcode.app",
}
SORT = {"": "name", "1": "name", "2": "dateadded", "3": "datemodified",
        "4": "datecreated", "5": "kind"}
DISPLAY = {"": "folder", "0": "stack", "1": "folder"}
VIEW = {"": "auto", "0": "auto", "1": "fan", "2": "grid", "3": "list"}


class DesktopError(ValueError):
    """Safe diagnostic without preference values or command arguments."""


def command(*args, data=None):
    return subprocess.run(list(args), input=data, check=True, stdout=subprocess.PIPE,
                          stderr=subprocess.DEVNULL).stdout


def snapshot():
    data = command("defaults", "export", "com.apple.dock", "-")
    domain = plistlib.loads(data)
    if not all(isinstance(domain.get(key), list) for key in ("persistent-apps", "persistent-others")):
        raise DesktopError("Invalid Dock snapshot")
    return data


def tile_path(value):
    # dockutil writes POSIX paths (type 0). Only a URL has percent escapes.
    if not isinstance(value, str):
        raise DesktopError("Invalid Dock path")
    if not value.startswith("/"):
        match = re.fullmatch(r"file:(?://(?:localhost)?)?(/[^?#\s]*)", value, re.IGNORECASE)
        if not match or re.search(r"%(?![0-9a-fA-F]{2})|%2[fF]", value):
            raise DesktopError("Invalid Dock URL")
        value = unquote(match[1], errors="strict")
    if (value.startswith("//") or re.search(r"[\x00-\x1f\x7f-\x9f\u2028\u2029]", value)
            or ".." in Path(value).parts):
        raise DesktopError("Unsafe Dock path")
    return value.rstrip("/") or "/"


def manifest(data):
    domain = plistlib.loads(data)
    lines = [HEADER]
    for section, tile in (("apps", "file-tile"), ("others", "directory-tile")):
        for item in domain["persistent-" + section]:
            if item.get("tile-type") != tile:
                continue
            fields = item["tile-data"]
            path = tile_path(fields["file-data"].get("_CFURLString"))
            if path.startswith(str(Path.home()) + "/"):
                path = "~" + path[len(str(Path.home())):]
            if section == "apps":
                if path.endswith(".app"):
                    condition = "if-installed" if path in OPTIONAL_APPS else "always"
                    lines.append(f"apps\tapp\t{condition}\t{path}")
            else:
                options = [str(fields.get(k, "")) for k in ("arrangement", "displayas", "showas")]
                lines.append("\t".join(["others", "folder", "always", path, *options]))
    return "\n".join(lines) + "\n"


def parse(text):
    header, *rows = text.splitlines()
    if header != HEADER:
        raise DesktopError("Invalid Dock header")
    plan = []
    paths = set()
    labels = set()
    seen_folder = False
    for row in rows:
        section, kind, condition, name, *options = row.split("\t")
        if not name.startswith(("/", "~/")) or "\0" in name:
            raise DesktopError("Invalid Dock path")
        path = Path(name).expanduser()
        if path.anchor == "//" or ".." in path.parts:
            raise DesktopError("Unsafe Dock path")
        # Dock snapshots always list apps first. dockutil derives a label from
        # the basename and refuses another such label in the same section.
        label = path.stem if path.suffix == ".app" else path.name
        key = (section, unicodedata.normalize("NFC", label))
        if path in paths or key in labels:
            raise DesktopError("Duplicate Dock entry or label")
        paths.add(path)
        labels.add(key)
        flags = []
        if (section, kind) == ("apps", "app") and not options and name.endswith(".app"):
            if seen_folder:
                raise DesktopError("Dock apps must precede folders")
            if condition == "if-installed" and name in OPTIONAL_APPS:
                if not path.exists():
                    continue
            elif condition != "always":
                raise DesktopError("Invalid Dock app condition")
        elif (section, kind, condition) == ("others", "folder", "always"):
            seen_folder = True
            sort, display, view = options
            if sort not in SORT or display not in DISPLAY or view not in VIEW:
                raise DesktopError("Invalid Dock folder options")
            flags = ["--display", DISPLAY[display], "--view", VIEW[view], "--sort", SORT[sort]]
        else:
            raise DesktopError("Invalid Dock row")
        if not path.is_dir():
            raise DesktopError("Missing required Dock item")
        plan.append(["--add", str(path), "--section", section, *flags])
    if not plan:
        raise DesktopError("No usable Dock entries")
    return plan


def matches(original):
    return plistlib.loads(snapshot()) == plistlib.loads(original)


def apply(plan, original):
    if not matches(original):
        raise DesktopError("Dock changed before rebuild")
    step = "dockutil --remove"
    try:
        command("dockutil", "--no-restart", "--remove", "all")
        for index, args in enumerate(plan, 1):
            step = f"dockutil --add #{index}"
            command("dockutil", "--no-restart", *args)
        step = "killall Dock"
        command("killall", "Dock")
        step = "Dock verification"
        current = snapshot()
        domain = plistlib.loads(current)
        count = len(domain["persistent-apps"]) + len(domain["persistent-others"])
        if count != len(plan) or parse(manifest(current)) != plan:
            raise DesktopError("Dock verification failed")
    except (Exception, KeyboardInterrupt) as error:
        # Never include command arguments, stderr or private preference values.
        if isinstance(error, subprocess.CalledProcessError):
            step += f" (exit {error.returncode})"
        try:
            command("defaults", "import", "com.apple.dock", "-", data=original)
            command("killall", "Dock")
            if not matches(original):
                raise DesktopError("Dock restore mismatch")
        except Exception:
            raise DesktopError(f"{step} failed; Dock restoration unverified; recover manually") from None
        raise DesktopError(f"{step} failed; previous domain restored") from None
