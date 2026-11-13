"""
WINS Core - Path Dialect Healer

A re-hosted Electron desktop is a native Linux process (POSIX paths) while its
device agent may still be a Windows PE running through the companion shim
(drive paths, Z: = /). Both talk to the same cloud, which validates and binds
filesystem paths in the dialect of the *device agent*. Without a translation a
folder picked in the desktop is registered as '/home/u/x', which the cloud
accepts as "authorized" but can never bind to a session
(`workspace_bind_failed`), while 'Z:\\home\\u\\x' is bindable but unknown
(`permission_denied`).

This healer installs the missing translation at the desktop <-> cloud
boundary without modifying the application bundle:

    resources/app/package.json                  shim application
    resources/app/wins-entry.js                 registers the preload, then requires the real main
    resources/app/wins-path-dialect-preload.js  injects the hook into the renderer main world
    resources/wins-real/app.asar                the original bundle, moved (not modified)
    resources/wins-real/app.asar.unpacked       symlink to resources/app.asar.unpacked

Electron looks for `resources/app.asar` before `resources/app`, so the bundle
is moved one directory down; it keeps its `app.asar` file name because
applications derive `app.asar.unpacked` paths from it. `heal(remove=True)`
moves it back and deletes the shim. The desktop <-> agent
boundary is translated separately by the companion bridge.
"""

import os
import json
import struct
from typing import Any, Dict, Optional

_HERE = os.path.dirname(os.path.abspath(__file__))
SHIM_DIRNAME = "app"
REAL_DIRNAME = "wins-real"
MARKER = "wins-path-dialect"
PACKAGE_KEYS = ("name", "productName", "version", "description", "author",
                "desktopName", "homepage", "license")


def read_asar_package(asar_path: str) -> Dict[str, Any]:
    """Reads package.json out of an asar archive without unpacking it."""
    with open(asar_path, "rb") as f:
        head = f.read(16)
        header_size = struct.unpack_from("<I", head, 4)[0]
        json_size = struct.unpack_from("<I", head, 12)[0]
        header = json.loads(f.read(json_size).decode("utf-8"))
        entry = header["files"]["package.json"]
        f.seek(8 + header_size + int(entry["offset"]))
        return json.loads(f.read(int(entry["size"])).decode("utf-8"))


class PathDialectHealer:
    """Installs the desktop <-> cloud path translation into an Electron install."""

    def __init__(self, app_protocol: str = "app"):
        self.app_protocol = app_protocol

    @staticmethod
    def locate_resources(target: str) -> Optional[str]:
        target = os.path.abspath(os.path.expanduser(target))
        for candidate in (target, os.path.join(target, "resources")):
            if (os.path.isfile(os.path.join(candidate, "app.asar"))
                    or os.path.isfile(os.path.join(candidate, REAL_DIRNAME, "app.asar"))):
                return candidate
        return None

    @staticmethod
    def find_asar(resources: str) -> Optional[str]:
        for candidate in (os.path.join(resources, "app.asar"),
                          os.path.join(resources, REAL_DIRNAME, "app.asar")):
            if os.path.isfile(candidate):
                return candidate
        return None

    @staticmethod
    def _relocate(resources: str, restore: bool, dry_run: bool, report: Dict[str, Any]) -> None:
        """Moves the bundle out of (or back into) Electron's first search slot."""
        top = os.path.join(resources, "app.asar")
        real_dir = os.path.join(resources, REAL_DIRNAME)
        moved = os.path.join(real_dir, "app.asar")
        link = moved + ".unpacked"
        if restore:
            if os.path.isfile(moved) and not os.path.exists(top):
                if not dry_run:
                    os.rename(moved, top)
                report["moved"].append([moved, top])
            if os.path.islink(link):
                if not dry_run:
                    os.unlink(link)
                report["removed"].append(link)
            if not dry_run and os.path.isdir(real_dir) and not os.listdir(real_dir):
                os.rmdir(real_dir)
            return
        if os.path.isfile(top):
            if os.path.exists(moved):
                raise RuntimeError(f"both {top} and {moved} exist; refusing to choose")
            if not dry_run:
                os.makedirs(real_dir, exist_ok=True)
                os.rename(top, moved)
            report["moved"].append([top, moved])
        if os.path.isdir(top + ".unpacked") and not os.path.lexists(link):
            if not dry_run:
                os.makedirs(real_dir, exist_ok=True)
                os.symlink(os.path.join("..", "app.asar.unpacked"), link)
            report["written"].append(link)

    @staticmethod
    def _template(name: str) -> str:
        with open(os.path.join(_HERE, name), "r", encoding="utf-8") as f:
            return f.read()

    def render(self, package: Dict[str, Any]) -> Dict[str, str]:
        real_main = package.get("main") or "index.js"
        shim_package = {k: package[k] for k in PACKAGE_KEYS if k in package}
        shim_package["main"] = "wins-entry.js"
        shim_package["winsShim"] = {"kind": MARKER, "realMain": real_main}
        hook = self._template("hook.js")
        preload = (self._template("preload.template.js")
                   .replace("/*@HOOK@*/", hook)
                   .replace("/*@CONTROLS@*/", self._template("controls.js"))
                   .replace("@APP_PROTOCOL@", self.app_protocol))
        entry = self._template("entry.template.js").replace("@REAL_MAIN@", real_main)
        return {
            "package.json": json.dumps(shim_package, indent=2) + "\n",
            "wins-entry.js": entry,
            "wins-path-dialect-preload.js": preload,
        }

    def heal(self, target: str, dry_run: bool = False, remove: bool = False) -> Dict[str, Any]:
        report: Dict[str, Any] = {"target": target, "resources": None, "written": [],
                                  "moved": [], "removed": [], "errors": []}
        resources = self.locate_resources(target)
        if not resources:
            report["errors"].append("app.asar not found under target")
            return report
        report["resources"] = resources
        shim_dir = os.path.join(resources, SHIM_DIRNAME)
        existing = os.path.join(shim_dir, "package.json")
        if os.path.exists(shim_dir):
            ours = False
            try:
                with open(existing, "r", encoding="utf-8") as f:
                    ours = (json.load(f).get("winsShim") or {}).get("kind") == MARKER
            except Exception:
                ours = False
            if not ours:
                report["errors"].append(f"{shim_dir} exists and was not created by WINS; refusing to touch it")
                return report
        try:
            files = self.render(read_asar_package(self.find_asar(resources)))
        except Exception as e:
            report["errors"].append(f"cannot read app.asar package.json: {e}")
            return report
        if remove:
            for name in files:
                path = os.path.join(shim_dir, name)
                if os.path.isfile(path):
                    if not dry_run:
                        os.remove(path)
                    report["removed"].append(path)
            if not dry_run and os.path.isdir(shim_dir) and not os.listdir(shim_dir):
                os.rmdir(shim_dir)
            self._relocate(resources, True, dry_run, report)
            return report
        try:
            self._relocate(resources, False, dry_run, report)
        except Exception as e:
            report["errors"].append(str(e))
            return report
        if not dry_run:
            os.makedirs(shim_dir, exist_ok=True)
        for name, content in files.items():
            path = os.path.join(shim_dir, name)
            if not dry_run:
                with open(path, "w", encoding="utf-8") as f:
                    f.write(content)
            report["written"].append(path)
        return report
