import os
import subprocess
import tempfile
import unittest

from core.healers.native_exec import NativeExecHealer, SRC, STUB_NAMES, DAEMON_NAME, DIR_NAME


class TestNativeExec(unittest.TestCase):
    def test_source_hash_is_stable(self):
        self.assertEqual(NativeExecHealer.source_hash(), NativeExecHealer.source_hash())
        self.assertEqual(len(NativeExecHealer.source_hash()), 16)

    def test_dry_run_installs_nothing(self):
        with tempfile.TemporaryDirectory() as d:
            rep = NativeExecHealer().install(d, dry_run=True)
            self.assertEqual(rep["installed"], [DAEMON_NAME] + list(STUB_NAMES))
            self.assertFalse(os.path.exists(os.path.join(d, DIR_NAME)))

    def test_missing_go_is_reported_not_raised(self):
        with tempfile.TemporaryDirectory() as cache, tempfile.TemporaryDirectory() as d:
            h = NativeExecHealer(cache_dir=cache)
            h.go = None
            rep = h.install(d)
            self.assertIsNotNone(rep["error"])
            self.assertFalse(os.path.exists(os.path.join(d, DIR_NAME)))

    @unittest.skipUnless(NativeExecHealer().go, "go toolchain not available")
    def test_install_and_remove(self):
        with tempfile.TemporaryDirectory() as d:
            rep = NativeExecHealer().install(d)
            self.assertIsNone(rep["error"], rep["error"])
            for name in (DAEMON_NAME,) + STUB_NAMES:
                self.assertTrue(os.access(os.path.join(d, DIR_NAME, name), os.X_OK), name)
            # The stub is one PE under three names.
            with open(os.path.join(d, DIR_NAME, "git.exe"), "rb") as f:
                self.assertEqual(f.read(2), b"MZ")
            self.assertTrue(NativeExecHealer.remove(d))
            self.assertFalse(os.path.exists(os.path.join(d, DIR_NAME)))

    @unittest.skipUnless(NativeExecHealer().go, "go toolchain not available")
    def test_go_unit_tests(self):
        go = NativeExecHealer().go
        env = dict(os.environ, GOPROXY="off", GOTOOLCHAIN="local")
        r = subprocess.run([go, "test", "-count=1", "./..."], cwd=SRC, env=env,
                           capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)


if __name__ == "__main__":
    unittest.main()
