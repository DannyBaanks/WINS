"""
WINS Core - Native Exec Healer

A Windows companion re-hosted under Wine spawns tools by their Windows name:
``git.exe`` for repository state, ``pwsh.exe`` / ``powershell.exe`` for the
agent terminal. Inside the prefix those are MinGit (slow on a Linux-written
index: every stat differs, so each ``git status`` re-hashes the tree) and
Wine's PowerShell stub (no PowerShell at all).

This healer installs, next to the companion binaries, a directory
``wins-native-exec/`` that holds:

* ``wins-execd`` - native Linux daemon (loopback TCP, random port, 0600 token
  file) that runs the real Linux ``git`` / ``pwsh`` with Windows<->native path
  translation and a pty for console callers;
* ``git.exe``, ``pwsh.exe``, ``powershell.exe`` - one Windows stub under
  three names; the companion shim puts this directory first on WINEPATH.

When the Windows caller kills a stub (a timed-out ``git status``), the daemon
kills the native process group, so calls can no longer pile up.

Sources: ``execproxy/`` (Go, standard library only). Builds are cached under
``~/.cache/wins/prebuilds/native-exec/<source hash>/``.
"""

import hashlib
import os
import shutil
import subprocess
from typing import Any, Dict, List, Optional

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, "execproxy")
DIR_NAME = "wins-native-exec"
STUB_NAMES = ("git.exe", "pwsh.exe", "powershell.exe")
DAEMON_NAME = "wins-execd"


class NativeExecHealer:
    def __init__(self, cache_dir: Optional[str] = None, go: Optional[str] = None):
        self.cache_dir = os.path.expanduser(cache_dir or "~/.cache/wins/prebuilds/native-exec")
        self.go = go or shutil.which("go") or self._find_go()

    @staticmethod
    def _find_go() -> Optional[str]:
        for cand in ("~/.local/bin/go", "~/go/bin/go", "/usr/local/go/bin/go", "/usr/lib/go/bin/go"):
            p = os.path.expanduser(cand)
            if os.path.isfile(p) and os.access(p, os.X_OK):
                return p
        return None

    @staticmethod
    def source_hash() -> str:
        h = hashlib.sha256()
        for root, dirs, files in os.walk(SRC):
            dirs.sort()
            for f in sorted(files):
                if not (f.endswith(".go") or f == "go.mod"):
                    continue
                p = os.path.join(root, f)
                h.update(os.path.relpath(p, SRC).encode())
                with open(p, "rb") as fh:
                    h.update(fh.read())
        return h.hexdigest()[:16]

    def _go_env(self, goos: str) -> Dict[str, str]:
        env = dict(os.environ)
        env.update({"GOOS": goos, "GOARCH": "amd64", "CGO_ENABLED": "0",
                    "GOFLAGS": "-trimpath", "GOPROXY": "off", "GOTOOLCHAIN": "local"})
        return env

    def build(self) -> Dict[str, Any]:
        """Build (or reuse) the daemon and the stub. Returns paths or an error.

        Two concurrent `wins heal-bin` runs (several apps healing at once) used
        to both see the binaries missing and write the same output files
        directly with `go build -o`; a process dying mid-build left a
        truncated binary that passed `os.path.isfile` forever. Serialized with
        an flock and each binary is built to a temp name and renamed into
        place, so a crash can never leave a half-written file behind.
        """
        import fcntl

        out = os.path.join(self.cache_dir, self.source_hash())
        daemon = os.path.join(out, DAEMON_NAME)
        stub = os.path.join(out, "wins-exec-stub.exe")
        if os.path.isfile(daemon) and os.path.isfile(stub):
            return {"ok": True, "daemon": daemon, "stub": stub, "cached": True}
        if not self.go:
            return {"ok": False, "error": "go toolchain not found (needed once to build wins-execd)"}
        os.makedirs(out, exist_ok=True)
        with open(os.path.join(out, ".lock"), "w") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            # Re-check under the lock: another build may have finished while
            # we waited for it.
            if os.path.isfile(daemon) and os.path.isfile(stub):
                return {"ok": True, "daemon": daemon, "stub": stub, "cached": True}
            steps = [
                ("linux", ["build", "-ldflags=-s -w", "-o", daemon + ".tmp",
                            "./cmd/wins-execd"]),
                ("windows", ["build", "-ldflags=-s -w", "-o", stub + ".tmp",
                             "./cmd/wins-exec-stub"]),
            ]
            for goos, args in steps:
                r = subprocess.run([self.go] + args, cwd=SRC, env=self._go_env(goos),
                                   capture_output=True, text=True)
                if r.returncode != 0:
                    return {"ok": False, "error": f"go build ({goos}) failed: {r.stderr.strip()[-800:]}"}
            # Rename only after BOTH builds succeeded: never a mixed pair.
            os.replace(daemon + ".tmp", daemon)
            os.replace(stub + ".tmp", stub)
        return {"ok": True, "daemon": daemon, "stub": stub, "cached": False}

    def install(self, bin_dir: str, dry_run: bool = False) -> Dict[str, Any]:
        """Place wins-native-exec/ inside bin_dir (idempotent)."""
        dest = os.path.join(bin_dir, DIR_NAME)
        report: Dict[str, Any] = {"dir": dest, "installed": [], "error": None}
        if dry_run:
            report["installed"] = [DAEMON_NAME] + list(STUB_NAMES)
            return report
        b = self.build()
        if not b["ok"]:
            report["error"] = b["error"]
            return report
        os.makedirs(dest, exist_ok=True)
        pairs: List[tuple] = [(b["daemon"], DAEMON_NAME)] + [(b["stub"], n) for n in STUB_NAMES]
        for src, name in pairs:
            target = os.path.join(dest, name)
            tmp = f"{target}.{os.getpid()}.{id(report):x}.tmp"
            shutil.copy2(src, tmp)
            os.chmod(tmp, 0o755)
            os.replace(tmp, target)  # atomic: a running stub keeps its old inode
            report["installed"].append(name)
        return report

    @staticmethod
    def remove(bin_dir: str) -> bool:
        """Remove only the files this healer installs."""
        dest = os.path.join(bin_dir, DIR_NAME)
        if not os.path.isdir(dest):
            return False
        for name in (DAEMON_NAME, "execproxy.json") + STUB_NAMES:
            p = os.path.join(dest, name)
            if os.path.isfile(p):
                os.remove(p)
        try:
            os.rmdir(dest)
        except OSError:
            pass
        return True
