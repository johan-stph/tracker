"""Exercise publishing without a token, network or real repository changes."""
import base64
import hashlib
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from release import publish


class ReleaseTest(unittest.TestCase):
    def setUp(self):
        self.old = "class Tracker < Formula\nend\n"
        self.cask = None
        self.desktop_checksum = hashlib.sha256(b"desktop").hexdigest()
        self.checksum = hashlib.sha256(b"binary").hexdigest()
        self.updates = []
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        cwd = os.getcwd()
        os.chdir(self.directory.name)
        self.addCleanup(os.chdir, cwd)
        self.archive = Path("target/dist/tracker-0.1.0-aarch64-apple-darwin.tar.gz")
        self.archive.parent.mkdir(parents=True)
        self.archive.write_bytes(b"binary")
        self.desktop = self.archive.with_name("tracker-desktop-0.1.0-aarch64-apple-darwin.zip")
        self.desktop.write_bytes(b"desktop")
        for mock in (
            patch.dict(os.environ, GITHUB_REPOSITORY=publish.REPO, GITHUB_REF_NAME="v0.1.0"),
            patch.object(publish, "api", self.api),
            patch.object(publish, "gh", self.gh),
            patch.object(publish.subprocess, "run"),
        ):
            self.run_cmd = mock.start()
            self.addCleanup(mock.stop)
        self.run_cmd.return_value.returncode = 1
        self.created = 0

    def api(self, path, *args):
        if path == "":
            return {"private": False}
        if path == "/git/trees/main?recursive=1":
            paths = [publish.FORMULA] + ([publish.CASK] if self.cask else [])
            return {"tree": [{"path": name} for name in paths]}
        if path.endswith("?ref=main"):
            old = self.cask if publish.CASK in path else self.old
            return {"content": base64.b64encode(old.encode()), "sha": "abc"}
        if path == "/releases/tags/v0.1.0":
            return {"assets": [{"name": self.archive.name, "id": 123}],
                    "draft": False, "prerelease": False}
        if path == "/contents/" + publish.CASK:
            self.assertEqual("sha=abc" in args, self.cask is not None)
            self.cask = base64.b64decode(args[-1].split("=", 1)[1]).decode()
            self.updates.append(self.cask)
            return
        self.assertEqual(path, "/contents/Formula/tracker.rb")
        self.assertIn("sha=abc", args)
        self.assertIn("branch=main", args)
        self.old = base64.b64decode(args[-1].split("=", 1)[1]).decode()
        self.updates.append(self.old)

    def gh(self, command, action, tag, *args):
        self.assertEqual((command, tag), ("release", "v0.1.0"))
        if action == "create":
            self.assertIn("--verify-tag", args)
            for asset in (self.archive, self.desktop):
                self.assertIn(str(asset), args)
                self.assertIn(str(asset) + ".sha256", args)
            self.created += 1
            return
        self.assertEqual(action, "download")
        dest = Path(args[args.index("--dir") + 1])
        self.assertIn(self.desktop.name, args)
        (dest / self.desktop.name).write_bytes(b"desktop")
        (dest / (self.desktop.name + ".sha256")).write_text(
            f"{self.desktop_checksum}  {self.desktop.name}\n")
        (dest / self.archive.name).write_bytes(b"binary")
        (dest / (self.archive.name + ".sha256")).write_text(
            f"{self.checksum}  {self.archive.name}\n")

    def test_create_then_retry(self):
        publish.publish()
        self.assertIn(self.checksum, self.old)
        self.assertIn(f"https://github.com/{publish.REPO}/releases/download/v0.1.0/{self.archive.name}", self.old)
        self.assertNotIn("Authorization", self.old)
        self.assertNotIn("cargo", self.old)
        self.run_cmd.return_value.returncode = 0
        publish.publish()
        self.assertEqual(self.created, 1)
        self.assertEqual(len(self.updates), 2)
        self.assertIn(self.desktop_checksum, self.cask)
        self.assertIn('depends_on formula: "johan-stph/tracker/tracker"', self.cask)
        self.assertIn('app "Tracker.app"', self.cask)

    def test_bad_desktop_checksum(self):
        self.desktop_checksum = "0" * 64
        with self.assertRaisesRegex(RuntimeError, "checksum"):
            publish.publish()
        self.assertFalse(self.updates)

    def test_retry_after_formula_update(self):
        publish.publish()
        self.cask = None
        self.updates.clear()
        self.run_cmd.return_value.returncode = 0
        publish.publish()
        self.assertEqual(self.updates, [self.cask])
        self.assertEqual(self.created, 1)

    def test_bad_checksum(self):
        self.checksum = "0" * 64
        with self.assertRaisesRegex(RuntimeError, "checksum"):
            publish.publish()
        self.assertFalse(self.updates)

    def test_older_version(self):
        self.old = '  version "0.2.0"'
        with self.assertRaisesRegex(RuntimeError, "downgrade"):
            publish.publish()
        self.assertEqual(self.created, 0)
