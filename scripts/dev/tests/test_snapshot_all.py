#!/usr/bin/env python3
"""The sandbox of scripts/dev/snapshot-all.py: macOS accepts the profile, and it refuses what it must. Run by hand or by
`Tests/OpenOrbitalKitTests/SnapshotIndexTests.swift`. Starts only /usr/bin/true, /bin/cat and /usr/bin/touch inside the sandbox."""
import importlib.util
import os
import pathlib
import subprocess
import tempfile
import unittest

HERE = pathlib.Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("snapshot_all", HERE.parent / "snapshot-all.py")
snapshot_all = importlib.util.module_from_spec(spec)
spec.loader.exec_module(snapshot_all)


class Sandbox(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.TemporaryDirectory()
        root = pathlib.Path(self.folder.name).resolve()
        self.out, self.home, self.user = root / "out", root / "home", root / "user"
        for path in (self.out, self.home, self.user / "Library/Preferences"):
            path.mkdir(parents=True)
        (self.user / "Library/Preferences/secret").write_text("x")

    def tearDown(self):
        self.folder.cleanup()

    def run_inside(self, binary, *arguments):
        profile = snapshot_all.sandbox_profile(binary, self.out, self.home, self.user)
        return subprocess.run(["/usr/bin/sandbox-exec", "-p", profile, binary, *map(str, arguments)], capture_output=True).returncode

    def test_the_profile_is_valid(self):
        self.assertEqual(self.run_inside("/usr/bin/true"), 0)

    def test_files(self):
        self.assertEqual(self.run_inside("/usr/bin/touch", self.out / "a"), 0)
        self.assertNotEqual(self.run_inside("/usr/bin/touch", self.user / "a"), 0)
        self.assertNotEqual(self.run_inside("/bin/cat", self.user / "Library/Preferences/secret"), 0)

    def test_it_refuses_devices_programs_and_the_network(self):
        profile = snapshot_all.sandbox_profile("/usr/bin/true", self.out, self.home, self.user)
        for rule in ("(deny iokit-open*)", "(deny lsopen)", "(deny process-fork)", "(deny process-exec*)", "(deny network*)",
                     "(deny appleevent-send)", "(deny file-write*)", "com.apple.cfprefsd", "com.apple.distributed_notifications"):
            self.assertIn(rule, profile)


if __name__ == "__main__":
    unittest.main()
