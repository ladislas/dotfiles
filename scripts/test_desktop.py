"""Synthetic desktops only. No command may reach the host."""
import os
import plistlib
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import desktop_state as sync
import desktop_dock as dock


class Desktop(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        base = Path(temp.name).resolve()
        self.home = base / "home"
        self.repo = base / "repo"
        self.local = self.home / "Library"
        self.tracked = self.repo / "Library"
        self.tsv = self.repo / "config/dock.tsv"
        self.tsv.parent.mkdir(parents=True)
        self.folder = self.home / "Folder"
        self.folder.mkdir(parents=True)
        self.manifest = dock.HEADER + "\nothers\tfolder\talways\t~/Folder\t\t0\t2\n"
        self.tsv.write_text(self.manifest)
        self.original = {"persistent-apps": [], "persistent-others": [], "opaque": 1}
        self.state = self.original.copy()
        self.run_process = subprocess.run
        self.calls = []
        self.failure = ""
        self.raw_sections = set()
        for mock in (patch.dict(os.environ, HOME=str(self.home), CI="1"),
                     patch.object(subprocess, "run", self.command),
                     patch.object(dock, "OPTIONAL_APPS", {"~/Absent.app"}),
                     patch.object(sync, "installed", return_value=True),
                     patch.object(shutil, "which", return_value="/stub")):
            mock.start()
            self.addCleanup(mock.stop)
        self.tree = Path("Developer/Xcode/UserData")
        self.hidden = self.tree / "Provisioning Profiles/keep"
        self.file = Path(sync.FILES[0])
        for root, value in ((self.local, b"old"), (self.tracked, b"new")):
            for name in (*sync.FILES, *sync.PREFERENCES, self.hidden):
                path = root / name
                path.parent.mkdir(parents=True, exist_ok=True)
                sample = {"HideTab": True, "gapSize": 1, "extensionTables": True,
                          "AppleSymbolicHotKeys": {"1": {"enabled": True}}}
                path.write_bytes(plistlib.dumps(sample) if name in sync.PREFERENCES else value)
                os.utime(path, (100, 100))

    def command(self, args, **kwargs):
        self.calls.append(args)
        cmd, *rest = args
        output = b""
        if cmd == "defaults":
            if rest[0] == "export":
                output = plistlib.dumps(self.state)
            elif self.failure != "restore":
                self.state = plistlib.loads(kwargs["input"])
        elif cmd == "dockutil":
            if "--remove" in rest:
                self.state["persistent-apps"] = []
                self.state["persistent-others"] = []
            elif self.failure == "interrupt":
                raise KeyboardInterrupt
            elif self.failure in ("add", "restore") and len(self.state["persistent-others"]) == 1:
                raise subprocess.CalledProcessError(1, args)
            elif self.failure != "silent":
                path = Path(rest[rest.index("--add") + 1])
                section = rest[rest.index("--section") + 1]
                if section == "others":
                    self.assertEqual(rest[-6:], ["--display", "stack", "--view", "grid", "--sort", "name"])
                items = self.state["persistent-" + section]
                tile = self.tile(path, section)
                label = tile["tile-data"]["file-label"]
                if any(t["tile-data"]["file-label"] == label for t in items):
                    raise subprocess.CalledProcessError(1, args)
                items.append(tile)
        elif cmd == "osascript":
            if self.failure == "denied":
                raise subprocess.CalledProcessError(1, args)
            output = b"busy\n" if self.failure == "busy" else b"stopped\n"
        elif cmd not in ("killall", "mdfind", "open"):
            self.fail("unexpected command")
        return subprocess.CompletedProcess(args, 0, stdout=output)

    def tile(self, path, section):
        raw = section in self.raw_sections
        data = {"file-label": path.stem if path.suffix == ".app" else path.name,
                "file-data": {"_CFURLString": str(path) if raw else path.as_uri(),
                              "_CFURLStringType": 0 if raw else 15}}
        if section == "others":
            data.update(arrangement=1, displayas=0, showas=2)
        return {"tile-type": "directory-tile" if section == "others" else "file-tile",
                "tile-data": data}

    def test_private_export(self):
        self.seed_dock()
        name = "Preferences/com.googlecode.iterm2.plist"
        guid = "00000000-0000-4000-8000-000000000001"
        profile = {"Name": "Default", "Guid": guid, "Rows": 42,
                   "Foreground Color": {"Red Component": 0.5, "Account": "PRIVATE"},
                   "Command": "/Users/PRIVATE", "History": ["PRIVATE"]}
        data = {"New Bookmarks": [profile], "Account": "PRIVATE", "HideTab": True}
        (self.tracked / name).write_bytes(plistlib.dumps(data))
        data["New Bookmarks"].append({"Name": "PRIVATE", "Guid": "local"})
        (self.local / name).write_bytes(plistlib.dumps(data))
        retired = ["Services/example.workflow/file", "Spelling/LocalDictionary",
                   "Preferences/com.apple.dt.Xcode.plist", "Preferences/com.uranusjr.macdown.plist",
                   "Preferences/net.freemacsoft.AppCleaner.plist", "Colors/unreviewed.clr",
                   self.tree / "IDEFindNavigatorScopes.plist"]
        for key in retired:
            path = self.local / key
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(b"PRIVATE")
        self.run_sync("export")
        result = plistlib.loads((self.tracked / name).read_bytes())
        self.assertNotIn("PRIVATE", str(result))
        self.assertEqual(result["New Bookmarks"][0]["Rows"], 42)
        for key in retired:
            self.assertFalse((self.tracked / key).exists())
        # Inspect actual index blobs in a new private repository, not just the working file.
        def git(*args):
            return self.run_process(["/usr/bin/git", *args], cwd=self.repo, check=True,
                                    env={"HOME": str(self.home), "GIT_CONFIG_NOSYSTEM": "1"},
                                    stdout=subprocess.PIPE).stdout

        git("init", "-q")
        git("add", "Library")
        self.assertEqual(plistlib.loads(git("show", ":Library/" + name)), result)
        for key in retired:
            self.assertNotIn(str(key).encode(), git("ls-files"))
        profile["Rows"] = 10
        (self.local / name).write_bytes(plistlib.dumps(data))
        self.run_sync()
        self.run_sync()
        profile["Rows"] = 42
        self.assertEqual(plistlib.loads((self.local / name).read_bytes()), data)
        # A fresh app has no local profile to merge with.
        (self.local / name).unlink()
        self.run_sync()
        self.assertEqual(plistlib.loads((self.local / name).read_bytes()), result)

    def test_badge_round_trip(self):
        self.seed_dock()
        local = self.local / sync.prefs.ITERM
        tracked = self.tracked / sync.prefs.ITERM
        reviewed = {"Name": "Default", "Guid": "00000000-0000-4000-8000-000000000001"}
        tracked.write_bytes(plistlib.dumps({"New Bookmarks": [reviewed]}))
        bindings = {"Badge Color": "user.tint", "Badge Color (Light)": "user.light_2",
                    "Badge Color (Dark)": "user.dark"}
        profile = {**reviewed, "Badge Text": r"\(user.status_1?)", "Bindings": bindings,
                   "Badge Color": {"Red Component": 0.5}, "Badge Font": "Helvetica-Bold",
                   "Badge Max Width": 0.95, "Badge Max Height": 0.25,
                   "Badge Top Margin": 0, "Badge Right Margin": 3.5}
        source = dict(profile, Bindings={**bindings, "Tab Color": "user.private"})
        local.write_bytes(plistlib.dumps({"New Bookmarks": [source]}))
        self.run_sync("export")
        expected = {"New Bookmarks": [profile]}
        self.assertEqual(plistlib.loads(tracked.read_bytes()), expected)

        local.unlink()
        self.run_sync()
        self.assertEqual(plistlib.loads(local.read_bytes()), expected)
        other = {"Guid": "private", "Name": "Local"}
        profile["Command"] = "local"
        bindings["Tab Color"] = "user.local"
        expected["New Bookmarks"].insert(0, other)
        stale = {**profile, "Badge Text": "old", "Bindings": {"Tab Color": "user.local"}}
        local.write_bytes(plistlib.dumps({"New Bookmarks": [other, stale]}))
        for _ in range(2):
            self.run_sync()
            self.assertEqual(plistlib.loads(local.read_bytes()), expected)

    def test_unsupported_badges_are_not_shared(self):
        name = sync.prefs.ITERM
        reviewed = {"Name": "Default", "Guid": "00000000-0000-4000-8000-000000000001"}
        local = {**reviewed, "Badge Text": "local", "Badge Font": "Menlo",
                 "Bindings": {"Badge Color": "user.local"}, "Badge Top Margin": 4}
        previous = plistlib.dumps({"New Bookmarks": [local]})
        for text, color in (("literal", "red"), (r"\(user.name)", "user.tint()"),
                            (r"\(user.fn()?)", "user.tint.extra"),
                            (r"\(user.a?)\(user.b?)", "user.tint\n"),
                            (b"opaque", {"expression": "user.tint", "owner": "palette"})):
            with self.subTest(text=text):
                unsafe = {**reviewed, "Rows": 42, "Badge Text": text,
                          "Bindings": {"Badge Color": color, "Tab Color": "user.other"},
                          "Badge Font": "/private/font", "Badge Max Width": 95,
                          "Badge Max Height": True, "Badge Right Margin": float("inf"),
                          "Badge Top Margin": -1}
                source = plistlib.dumps({"New Bookmarks": [unsafe]})
                for exporting, base in ((True, reviewed), (False, local)):
                    result = sync.prefs.render(name, source, previous, exporting)
                    self.assertEqual(plistlib.loads(result), {"New Bookmarks": [dict(base, Rows=42)]})

    def test_profile_roster_survives_missing_portable_fields(self):
        self.seed_dock()
        name = sync.prefs.ITERM
        guid = "00000000-0000-4000-8000-000000000001"
        reviewed = {"Guid": guid, "Name": "Reviewed", "Rows": 42}
        (self.tracked / name).write_bytes(plistlib.dumps({
            "New Bookmarks": [dict(reviewed, Command="PRIVATE")]}))
        local = {"Guid": guid, "Name": "PRIVATE", "Working Directory": "/Users/PRIVATE"}
        other = {"Guid": "00000000-0000-4000-8000-000000000002", "Name": "Other", "Rows": 33}
        results = []
        for rows in (None, 55):
            if rows:
                local["Rows"] = rows
            (self.local / name).write_bytes(plistlib.dumps({
                "HideTab": True, "New Bookmarks": [local, other]}))
            self.run_sync("export")
            results.append(plistlib.loads((self.tracked / name).read_bytes()))
        self.assertEqual(results, [
            {"HideTab": True, "New Bookmarks": [reviewed]},
            {"HideTab": True, "New Bookmarks": [dict(reviewed, Rows=55)]},
        ])

    def test_nested_preferences(self):
        self.seed_dock()
        cases = {
            sync.prefs.MACDOWN: ("editorBaseFontInfo", {"name": "Mono", "size": 13}),
            sync.prefs.RECTANGLE: ("maximize", {"keyCode": 7, "modifierFlags": 42}),
            sync.prefs.HOTKEYS: ("AppleSymbolicHotKeys", {"7": {"enabled": False}}),
            sync.prefs.ITERM: ("GlobalKeyMap", {"0x1-0x2": {"Action": 2, "Text": ""}}),
        }
        for name, (field, approved) in cases.items():
            value = dict(approved, history="PRIVATE")
            if name == sync.prefs.ITERM:
                value["0x2-0x3"] = {"Action": 10, "Text": "/Users/PRIVATE"}
            (self.local / name).write_bytes(plistlib.dumps({field: value, "Account": "PRIVATE"}))
        self.run_sync("export")
        for name, (field, approved) in cases.items():
            self.assertEqual(plistlib.loads((self.tracked / name).read_bytes()), {field: approved})
            (self.local / name).write_bytes(plistlib.dumps({field: {"local": 1}, "Account": "PRIVATE"}))
        self.run_sync()
        for name, (field, approved) in cases.items():
            self.assertEqual(plistlib.loads((self.local / name).read_bytes()),
                             {field: dict(approved, local=1), "Account": "PRIVATE"})

    def test_unavailable_preferences(self):
        self.seed_dock()
        path = self.local / sync.prefs.MACDOWN
        path.write_bytes(plistlib.dumps({"Account": "PRIVATE"}))
        shared = self.tracked / sync.prefs.MACDOWN
        before = shared.read_bytes()
        self.run_sync("export")
        self.assertEqual(shared.read_bytes(), before)
        with patch.object(sync, "installed", side_effect=lambda app: app != "MacDown 3000"):
            self.run_sync()
        self.assertEqual(plistlib.loads(path.read_bytes()), {"Account": "PRIVATE"})
        self.assertFalse(any("MacDown" in c or "AppCleaner" in c for c in self.calls))
        path.write_bytes(b"malformed")
        self.calls.clear()
        with self.assertRaises(ValueError):
            self.run_sync()
        self.assertFalse(any(c[0] in ("osascript", "dockutil") for c in self.calls))

    def test_path_formats(self):
        app = self.home / "My %20 App.app"
        folder = self.home / "Space %25 and 100%"
        app.mkdir()
        folder.mkdir()
        expected = (dock.HEADER + "\napps\tapp\talways\t~/My %20 App.app\n"
                    "others\tfolder\talways\t~/Space %25 and 100%\t1\t0\t2\n")
        for self.raw_sections in (set(), {"apps"}, {"others"}, {"apps", "others"}):
            self.state["persistent-apps"] = [self.tile(app, "apps")]
            self.state["persistent-others"] = [self.tile(folder, "others")]
            with self.subTest(raw=self.raw_sections, direction="export"):
                self.run_sync("export")
                self.assertEqual(self.tsv.read_text(), expected)
            with self.subTest(raw=self.raw_sections, direction="apply"):
                self.tsv.write_text(expected)
                self.run_sync()
                self.assertEqual(dock.manifest(plistlib.dumps(self.state)), expected)

    def test_local_file_urls(self):
        for prefix in ("file:", "file://", "file://localhost"):
            self.assertEqual(dock.tile_path(prefix + "/My%20%2520.app"), "/My %20.app")

    def test_unsafe_tile_paths(self):
        self.seed_dock()
        data = self.state["persistent-others"][0]["tile-data"]["file-data"]
        for value in ("relative", "//server/path", "/bad\tfield", "/bad\nrow", "/a/../b",
                      "https://example.org/a", "file://remote/a", "file:////remote/a",
                      "file:///bad%", "file:///bad%xx", "file:///%FF", "file:///%00",
                      "file:///bad path", "file:///a%2fb", "file:///a/%2E%2E/b",
                      "file:///bad%0Arow", "file:///a?b", "file:///a#b"):
            data["_CFURLString"] = value
            with self.subTest(value=value), self.assertRaises(ValueError):
                dock.manifest(plistlib.dumps(self.state))

    def test_invalid_plans_stop_before_setup(self):
        for name in ("Example.app", "Other/Example.app", "Other/Folder"):
            (self.home / name).mkdir(parents=True)
        app = "apps\tapp\talways\t~/Example.app\n"
        folder = "others\tfolder\talways\t~/Folder\t\t0\t2\n"
        for rows in (app + app, folder + app, app + app.replace("~/", "~/Other/"),
                     folder + folder.replace("~/", "~/Other/")):
            self.tsv.write_text(dock.HEADER + "\n" + rows)
            self.calls.clear()
            before = {p: p.read_bytes() for p in self.local.rglob("*") if p.is_file()}
            with self.subTest(rows=rows):
                with self.assertRaises(ValueError):
                    self.run_sync()
                self.assertFalse(any(c[:2] != ["defaults", "export"] for c in self.calls))
                self.assertEqual({p: p.read_bytes() for p in self.local.rglob("*") if p.is_file()}, before)

    def seed_dock(self):
        self.state["persistent-others"] = [{
            "tile-type": "directory-tile",
            "tile-data": {"file-data": {"_CFURLString": self.folder.as_uri()},
                          "arrangement": 1, "displayas": 0, "showas": 2},
        }]

    def run_sync(self, direction="apply"):
        return sync.sync(direction, self.repo)

    def test_preflight(self):
        for direction, source in (("apply", self.tracked), ("export", self.local)):
            self.seed_dock()
            for name in (sync.prefs.HOTKEYS, sync.FILES[1]):
                path = source / name
                saved = source / "saved"
                path.rename(saved)
                for invalid in ("missing", "empty", "wrong", "link", "unreadable"):
                    if invalid == "missing" and name == sync.FILES[1] and direction == "export":
                        continue
                    if invalid == "link":
                        path.symlink_to(saved)
                    elif invalid == "unreadable":
                        shutil.copytree(saved, path) if saved.is_dir() else shutil.copy(saved, path)
                        path.chmod(0)
                    elif invalid != "missing":
                        if saved.is_dir() == (invalid == "empty"):
                            path.mkdir()
                        else:
                            path.write_bytes(b"" if invalid == "empty" else b"x")
                    with self.subTest(direction=direction, name=name, invalid=invalid):
                        with self.assertRaises((ValueError, OSError)):
                            self.run_sync(direction)
                    if path.is_symlink() or path.is_file():
                        path.unlink()
                    elif path.exists():
                        path.chmod(0o700)
                        shutil.rmtree(path)
                saved.rename(path)
        self.assertFalse(any(c[0] == "dockutil" for c in self.calls))
        self.assertEqual((self.local / self.file).read_bytes(), b"old")
        self.assertEqual((self.tracked / self.file).read_bytes(), b"new")

    def test_bad_manifest_or_tools(self):
        for suffix in ("", "apps\tapp\talways\t/missing.app", "apps\tapp\tif-installed\t/unknown.app",
                       "apps\tapp\tif-installed\t~/Absent.app",
                       "others\tfolder\talways\t~/Folder\t1", "others\tfolder\talways\t~/Folder\t1\t3\t0",
                       "bad\tapp\talways\t~/Folder"):
            self.tsv.write_text(dock.HEADER + "\n" + suffix)
            with self.assertRaises(ValueError):
                self.run_sync()
        for malformed in ("wrong header\n", self.manifest + "apps\tapp\talways\t~/Missing.app"):
            self.tsv.write_text(malformed)
            with self.assertRaises(ValueError):
                self.run_sync()
        self.tsv.write_text(self.manifest)
        with patch.object(shutil, "which", side_effect=lambda c: c != "dockutil"), self.assertRaises(ValueError):
            self.run_sync()
        self.assertFalse(any(c[0] != "defaults" for c in self.calls))

    def test_quit(self):
        self.seed_dock()
        for direction in ("apply", "export"):
            for self.failure in ("denied", "busy"):
                with self.assertRaises((ValueError, subprocess.CalledProcessError)):
                    self.run_sync(direction)
        self.assertEqual((self.local / self.file).read_bytes(), b"old")
        self.assertEqual((self.tracked / self.file).read_bytes(), b"new")
        self.assertFalse(any(c[0] == "dockutil" for c in self.calls))

    def test_round_trip(self):
        for direction, source, target in (("apply", self.tracked, self.local),
                                          ("export", self.local, self.tracked)):
            extra = target / "Colors/extra"
            extra.write_bytes(b"keep")
            (source / self.file).write_bytes(b"abc")
            (target / self.file).write_bytes(b"xyz")
            for root in (source, target):
                os.utime(root / self.file, (500, 500))
            before = (target / self.hidden).read_bytes()
            run = self.run_sync(direction)
            self.assertEqual(run.stat().st_mode & 0o777, 0o700)
            self.assertNotIn(self.repo, run.parents)
            self.assertEqual((target / self.file).read_bytes(), b"abc")
            self.assertEqual((run / "Library" / self.file).read_bytes(), b"xyz")
            self.assertFalse((run / "Library" / self.hidden).exists())
            self.assertEqual((target / self.hidden).read_bytes(), before)
            self.assertEqual(extra.read_bytes(), b"keep")
            self.assertEqual((run / "Library/Colors/extra").read_bytes(), b"keep")
            if direction == "export":
                self.assertEqual((run / "dock.tsv").read_text(), self.manifest)
                self.assertIn("1\t0\t2", self.tsv.read_text())
            extra.unlink()

    def test_recover_generations(self):
        self.seed_dock()
        for direction, source, target in (("export", self.local, self.tracked),
                                          ("apply", self.tracked, self.local)):
            with self.subTest(direction=direction):
                self.recover(direction, source, target)

    def recover(self, direction, source, target):
        def contents():
            return {p.relative_to(target): p.read_bytes() for p in target.rglob("*") if p.is_file()}

        removed = target / "Colors/extra"
        removed.write_bytes(b"first")
        (source / self.file).write_bytes(b"one")
        initial = contents()
        first = self.run_sync(direction)
        removed.unlink()
        (source / self.file).write_bytes(b"two")
        intermediate = contents()
        second = self.run_sync(direction)
        (source / self.file).write_bytes(b"three")
        latest = contents()
        real = sync.replace

        def interrupt(*args):
            real(*args)
            raise KeyboardInterrupt

        with patch.object(sync, "replace", interrupt), self.assertRaises(KeyboardInterrupt):
            self.run_sync(direction)
        self.assertNotEqual(contents(), latest)
        third, = set(first.parent.glob(direction + "-*")) - {first, second}
        for run, expected in ((third, latest), (second, intermediate), (first, initial)):
            shutil.copytree(run / "Library", target, dirs_exist_ok=True)
            self.assertEqual(contents(), expected)
        self.run_sync(direction)
        self.assertEqual((target / self.file).read_bytes(), b"three")
        self.assertEqual((first / "Library/Colors/extra").read_bytes(), b"first")
        removed.unlink()

    def test_created_and_optional(self):
        (self.local / self.file).unlink()
        self.tsv.write_text(dock.HEADER + "\napps\tapp\tif-installed\t~/Absent.app\n"
                            "others\tfolder\talways\t~/Folder\t\t0\t2\n")
        run = self.run_sync()
        self.assertEqual((self.local / self.file).read_bytes(), b"new")
        self.assertIn(f'"{self.file}": "create"', (run / "plan.json").read_text())
        self.assertFalse((run / "Library" / self.file).exists())
        self.assertEqual(sum("--add" in c for c in self.calls), 1)

    def test_unsafe_backup_and_destination(self):
        link = self.home / ".local"
        link.symlink_to(self.repo)
        with self.assertRaises(ValueError):
            self.run_sync()
        link.unlink()
        item = self.local / self.file
        item.unlink()
        item.symlink_to(self.local / self.hidden)
        with self.assertRaises(ValueError):
            self.run_sync()
        self.assertEqual((self.local / self.hidden).read_bytes(), b"old")
        self.assertFalse(any(c[0] == "dockutil" for c in self.calls))

    def test_false_success(self):
        with patch.object(os, "replace", return_value=None):
            with self.assertRaisesRegex(ValueError, "verification"):
                self.run_sync()
        self.assertEqual((self.local / self.file).read_bytes(), b"old")
        self.assertFalse(any(c[0] == "dockutil" for c in self.calls))

    def test_installed_apps(self):
        with patch.object(dock, "OPTIONAL_APPS", {"~/Example.app"}):
            (self.home / "Example.app").mkdir()
            (self.home / "Required.app").mkdir()
            plan = dock.parse(dock.HEADER + "\napps\tapp\tif-installed\t~/Example.app"
                              "\napps\tapp\talways\t~/Required.app")
        self.assertEqual([Path(args[1]).name for args in plan], ["Example.app", "Required.app"])

    def test_failed_backup(self):
        with patch.object(shutil, "copy2", lambda src, dst: dst.write_bytes(b"bad")):
            with self.assertRaisesRegex(ValueError, "verification"):
                self.run_sync()
        self.assertEqual((self.local / self.file).read_bytes(), b"old")
        self.assertFalse(any(c[0] == "dockutil" for c in self.calls))

    def test_optional_export_and_no_tiles(self):
        with self.assertRaises(ValueError):
            self.run_sync("export")
        self.seed_dock()
        shutil.rmtree(self.local / self.tree)
        self.run_sync("export")
        self.assertEqual((self.tracked / sync.FILES[4]).read_bytes(), b"new")
        self.assertEqual((self.tracked / self.hidden).read_bytes(), b"new")

    def test_dock_recovery(self):
        (self.home / "Second").mkdir()
        self.tsv.write_text(self.manifest + "others\tfolder\talways\t~/Second\t\t0\t2\n")
        for self.failure in ("add", "silent", "interrupt", "restore"):
            self.original["persistent-others"] = [{"tile-type": "spacer-tile"}]
            self.state = self.original.copy()
            message = "unverified" if self.failure == "restore" else "previous domain restored"
            with self.assertRaisesRegex(ValueError, message):
                self.run_sync()
            if self.failure != "restore":
                self.assertEqual(self.state, self.original)
        self.assertNotEqual(self.state, self.original)
        saved = list(self.home.rglob("Dock.plist"))
        self.assertEqual(len(saved), 4)
        for path in saved:
            self.assertEqual(plistlib.loads(path.read_bytes()), self.original)
        self.failure = ""
        dock.command("defaults", "import", "com.apple.dock", "-", data=saved[0].read_bytes())
        self.assertEqual(self.state, self.original)


if __name__ == "__main__":
    unittest.main()
