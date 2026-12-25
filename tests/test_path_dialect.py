#!/usr/bin/env python3
"""
WINS Test Suite - Path Dialect Healer Unit Tests
"""

import unittest
import os
import sys
import json
import struct
import tempfile
import shutil
import subprocess

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, REPO_ROOT)

from core.healers.path_dialect import PathDialectHealer, read_asar_package

HOOK = os.path.join(REPO_ROOT, "core", "healers", "path_dialect", "hook.js")


def write_asar(path, package):
    """Minimal asar archive holding only package.json."""
    body = json.dumps(package).encode("utf-8")
    header = json.dumps({"files": {"package.json": {"size": len(body), "offset": "0"}}}).encode("utf-8")
    padded = len(header) + (4 - len(header) % 4) % 4
    with open(path, "wb") as f:
        f.write(struct.pack("<IIII", 4, padded + 8, padded + 4, len(header)))
        f.write(header.ljust(padded, b"\0"))
        f.write(body)


class TestPathDialectHealer(unittest.TestCase):
    def setUp(self):
        self.scratch = tempfile.mkdtemp(prefix="wins-test-dialect-")
        self.resources = os.path.join(self.scratch, "resources")
        os.makedirs(os.path.join(self.resources, "app.asar.unpacked"))
        self.asar = os.path.join(self.resources, "app.asar")
        write_asar(self.asar, {"name": "Demo", "productName": "Demo Studio", "version": "1.2.3",
                               "main": "dist/index.js", "dependencies": {"x": "1"}})
        self.healer = PathDialectHealer()

    def tearDown(self):
        shutil.rmtree(self.scratch, ignore_errors=True)

    def test_reads_package_from_asar(self):
        self.assertEqual(read_asar_package(self.asar)["main"], "dist/index.js")

    def test_heal_installs_shim_and_relocates_bundle(self):
        report = self.healer.heal(self.scratch)
        self.assertEqual(report["errors"], [])
        self.assertFalse(os.path.exists(self.asar))
        moved = os.path.join(self.resources, "wins-real", "app.asar")
        self.assertTrue(os.path.isfile(moved))
        self.assertTrue(os.path.isdir(moved + ".unpacked"))
        with open(os.path.join(self.resources, "app", "package.json")) as f:
            package = json.load(f)
        self.assertEqual(package["name"], "Demo")
        self.assertEqual(package["version"], "1.2.3")
        self.assertEqual(package["main"], "wins-entry.js")
        self.assertNotIn("dependencies", package)
        with open(os.path.join(self.resources, "app", "wins-entry.js")) as f:
            entry = f.read()
        self.assertIn("'dist/index.js'", entry)
        with open(os.path.join(self.resources, "app", "wins-path-dialect-preload.js")) as f:
            preload = f.read()
        self.assertIn("function winsPathDialect", preload)
        self.assertNotIn("@HOOK@", preload)
        self.assertNotIn("@APP_PROTOCOL@", preload)

    def test_heal_is_idempotent_and_removable(self):
        self.healer.heal(self.scratch)
        again = self.healer.heal(self.scratch)
        self.assertEqual(again["errors"], [])
        self.assertEqual(again["moved"], [])
        removed = self.healer.heal(self.scratch, remove=True)
        self.assertEqual(removed["errors"], [])
        self.assertTrue(os.path.isfile(self.asar))
        self.assertFalse(os.path.exists(os.path.join(self.resources, "app")))
        self.assertFalse(os.path.exists(os.path.join(self.resources, "wins-real")))
        self.assertTrue(os.path.isdir(self.asar + ".unpacked"))

    def test_refuses_foreign_app_directory(self):
        os.makedirs(os.path.join(self.resources, "app"))
        with open(os.path.join(self.resources, "app", "package.json"), "w") as f:
            json.dump({"name": "someone-else"}, f)
        report = self.healer.heal(self.scratch)
        self.assertTrue(report["errors"])
        self.assertTrue(os.path.isfile(self.asar))

    def test_dry_run_writes_nothing(self):
        report = self.healer.heal(self.scratch, dry_run=True)
        self.assertEqual(report["errors"], [])
        self.assertTrue(os.path.isfile(self.asar))
        self.assertFalse(os.path.exists(os.path.join(self.resources, "app")))


@unittest.skipUnless(shutil.which("node"), "node is required for the hook tests")
class TestPathDialectHook(unittest.TestCase):
    def run_js(self, body):
        script = (
            "const h=require(%s);"
            "const api=h({deviceId:'DEV',roots:['/home','/tmp']},{global:{},noInstall:true});"
            "const t=(x,o)=>JSON.parse(api.translateJson(JSON.stringify(x),o));"
            "Promise.resolve((async()=>{%s})()).then(r=>console.log(JSON.stringify(r)));"
        ) % (json.dumps(HOOK), body)
        out = subprocess.run(["node", "-e", script], capture_output=True, text=True, timeout=60)
        self.assertEqual(out.returncode, 0, out.stderr)
        return json.loads(out.stdout)

    def test_outgoing_path_fields_become_drive_paths(self):
        r = self.run_js("return t({deviceId:'DEV',folderPath:'/home/u/My Dir/x',directory:{path:'/tmp/a'}},true)")
        self.assertEqual(r["folderPath"], "Z:\\home\\u\\My Dir\\x")
        self.assertEqual(r["directory"]["path"], "Z:\\tmp\\a")

    def test_outgoing_leaves_text_routes_and_other_devices_alone(self):
        r = self.run_js("return t({content:'/home/u/x',path:'/app',other:{deviceId:'PC2',folderPath:'/home/u/x'}},true)")
        self.assertEqual(r["content"], "/home/u/x")
        self.assertEqual(r["path"], "/app")
        self.assertEqual(r["other"]["folderPath"], "/home/u/x")

    def test_incoming_drive_paths_become_posix(self):
        r = self.run_js("return t({event:{path:'Z:\\\\home\\\\u\\\\x',note:'see Z:\\\\home in prose',c:'C:\\\\Users\\\\u'}},false)")
        self.assertEqual(r["event"]["path"], "/home/u/x")
        self.assertEqual(r["event"]["note"], "see Z:\\home in prose")
        self.assertEqual(r["event"]["c"], "C:\\Users\\u")

    def test_directory_id_round_trip(self):
        r = self.run_js(
            "const out=t({deviceId:'DEV',directoryId:'DEV:'+encodeURIComponent('/home/u/x')},true).directoryId;"
            "return [out, t({directoryId:out},false).directoryId]")
        self.assertEqual(r[0], "DEV:Z%3A%5Chome%5Cu%5Cx")
        self.assertEqual(r[1], "DEV:%2Fhome%2Fu%2Fx")

    def test_socket_packets(self):
        r = self.run_js(
            "return [api.translatePacket('42[\"message\",{\"deviceId\":\"DEV\",\"path\":\"/home/u/x\"}]',true),"
            "api.translatePacket('42/ns,7[\"m\",{\"p\":\"z:/home/u\"}]',false),api.translatePacket('2',true)]")
        self.assertEqual(r[0], '42["message",{"deviceId":"DEV","path":"Z:\\\\home\\\\u\\\\x"}]')
        self.assertEqual(r[1], '42/ns,7["m",{"p":"/home/u"}]')
        self.assertEqual(r[2], "2")

    def test_migration_connects_before_disconnecting(self):
        r = self.run_js(
            "const calls=[];const raw=async(u,i)=>{calls.push(JSON.parse(i.body));return {ok:true};};"
            "api.scheduleMigration([{deviceId:'DEV',folders:[{path:'/home/u/A',name:'A'},{path:'/home/u/B',name:'B'},"
            "{path:'Z:\\\\home\\\\u\\\\B',name:'B'}]},{deviceId:'PC2',folders:[{path:'/home/u/C',name:'C'}]}],"
            "'https://x/desktop.v1.DesktopService/GetDesktopDevices',{headers:{}},raw);await api.done();return calls")
        self.assertEqual([(c["action"], c["folderPath"]) for c in r], [
            (3, "Z:\\home\\u\\A"), (1, "/home/u/A"), (1, "/home/u/B")])

    def test_failed_connect_keeps_the_old_registration(self):
        r = self.run_js(
            "const calls=[];const raw=async(u,i)=>{calls.push(JSON.parse(i.body));return {ok:false,status:500};};"
            "api.scheduleMigration([{deviceId:'DEV',folders:[{path:'/home/u/A',name:'A'}]}],"
            "'https://x/s/GetDesktopDevices',{headers:{}},raw);await api.done();return calls")
        self.assertEqual([c["action"] for c in r], [3])

    def test_failed_disconnect_rolls_back_the_connect(self):
        # action 3 (connect drive) succeeds, action 1 (disconnect POSIX) fails:
        # the drive twin must be disconnected again so the folder survives in
        # its original POSIX form and migration retries later.
        r = self.run_js(
            "const calls=[];const raw=async(u,i)=>{const b=JSON.parse(i.body);calls.push(b);"
            "return {ok:!(b.action===1&&b.folderPath==='/home/u/A')};};"
            "api.scheduleMigration([{deviceId:'DEV',folders:[{path:'/home/u/A',name:'A'}]}],"
            "'https://x/s/GetDesktopDevices',{headers:{}},raw);await api.done();return calls")
        self.assertEqual([(c["action"], c["folderPath"]) for c in r], [
            (3, "Z:\\home\\u\\A"), (1, "/home/u/A"), (1, "Z:\\home\\u\\A")])

    def test_rollback_failure_reports_inconsistency_and_retries(self):
        # Both the POSIX disconnect and the rollback fail: the folder must not
        # be marked migrated so a later listing retries it.
        r = self.run_js(
            "const calls=[];const raw=async(u,i)=>{const b=JSON.parse(i.body);calls.push(b);"
            "if(b.action===3){return {ok:true};} "
            "if(b.action===1&&b.folderPath==='/home/u/A'){return {ok:false,status:500};} "
            "if(b.action===1&&b.folderPath!=='/home/u/A'){return {ok:false,status:500};} "
            "return {ok:true};};"
            "api.scheduleMigration([{deviceId:'DEV',folders:[{path:'/home/u/A',name:'A'}]}],"
            "'https://x/s/GetDesktopDevices',{headers:{}},raw);await api.done();return calls")
        self.assertEqual([(c["action"], c["folderPath"]) for c in r], [
            (3, "Z:\\home\\u\\A"), (1, "/home/u/A"), (1, "Z:\\home\\u\\A")])

    def test_dry_run_makes_no_calls(self):
        r = self.run_js(
            "const dry=h({deviceId:'DEV',roots:['/home','/tmp'],dryRun:true},{global:{},noInstall:true});"
            "const calls=[];const raw=async(u,i)=>{calls.push(JSON.parse(i.body));return {ok:true};};"
            "dry.scheduleMigration([{deviceId:'DEV',folders:[{path:'/home/u/A',name:'A'}]}],"
            "'https://x/s/GetDesktopDevices',{headers:{}},raw);await dry.done();return calls")
        self.assertEqual(r, [])


if __name__ == "__main__":
    unittest.main()
