"""合成目录回归。仅使用临时目录和自造标志字节，不生成可运行程序或有效媒体。"""
from pathlib import Path
import hashlib
import importlib.util
import json
import os
import plistlib
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

ENTRY = Path(__file__).resolve().parents[1] / "scripts" / "check_release_bundle.py"
SPEC = importlib.util.spec_from_file_location("realcalc_check", ENTRY)
check = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(check)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def snapshot(root):
    result = {}
    for f in root.rglob("*"):
        st = f.lstat()
        fingerprint = digest(f.read_bytes()) if f.is_file() and not f.is_symlink() else "-"
        result[str(f.relative_to(root))] = (st.st_mode, st.st_ino, st.st_mtime_ns, fingerprint)
    return result


class GateTest(unittest.TestCase):
    def setUp(self):
        self.box = tempfile.TemporaryDirectory(prefix="realcalc-synthetic-")
        self.addCleanup(self.box.cleanup)
        self.root = Path(self.box.name).resolve()
        self.app = self.root / "RealCalc.app"
        self.file = self.root / "reviewed.json"
        self.review = {"schema": 1, "version": "1.0.0", "files": {}}
        self.info = {"CFBundleIdentifier": "com.rancho.RealCalc", "CFBundleExecutable": "RealCalc",
                     "CFBundlePackageType": "APPL", "CFBundleShortVersionString": "1.0.0",
                     "LSMinimumSystemVersion": "15.0"}
        self.put(check.PLIST, plistlib.dumps(self.info))
        self.put(check.SEAL, plistlib.dumps({"files2": {"placeholder": {}}}))
        self.put(check.EXE, b"\xcf\xfa\xed\xfe\x0c\x00\x00\x01" + bytes(4) +
                 b"\x02\x00\x00\x00" + bytes(16))
        self.put(check.ICON, b"icns\x00\x00\x00\x08")
        self.put(check.ICON_SET + "Contents.json", b"{}")
        for i in range(10):
            self.put(check.ICON_SET + f"icon_{i}@2x.png", b"\x89PNG\r\n\x1a\n" + bytes([i]))
        for i in range(7):
            self.put(check.SKINS + f"panel {i}.png", b"\x89PNG\r\n\x1a\n" + bytes([i]))
        for i in range(4):
            self.put(check.SKINS + f"map{i}.json", b"[]")
        for name in ("key_up.wav", "key_down.wav"):
            self.put(check.SOUNDS + name, b"RIFFxxxxWAVE")
        self.save()
        for d in [self.app] + [d for d in self.app.rglob("*") if d.is_dir()]:
            d.chmod(0o755)

    def put(self, path, data):
        target = self.app / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(data)
        target.chmod(0o755 if path == check.EXE else 0o644)
        self.review["files"][path] = digest(data)
        return target

    def save(self):
        self.file.write_text(json.dumps(self.review), encoding="utf-8")
        self.file.chmod(0o600)

    def run_cli(self, *args):
        invocation = [sys.executable, "-I", "-B", str(ENTRY)] + [str(a) for a in args]
        return subprocess.run(invocation, capture_output=True, text=True,
                              timeout=15, cwd=self.root)

    def blocked(self):
        with self.assertRaises(check.Rejected):
            check.verify(self.app, self.file)

    def test_cli_accepted_without_writes(self):
        before = snapshot(self.root)
        proc = self.run_cli("--json", "--manifest", self.file, self.app)
        self.assertEqual(proc.returncode, 0, proc.stderr + proc.stdout)
        self.assertEqual(json.loads(proc.stdout)["checked_files"], 28)
        self.assertEqual(proc.stderr, "")
        self.assertEqual(before, snapshot(self.root))

    def test_cli_requires_independent_baseline(self):
        p = self.run_cli(self.app)
        self.assertEqual(p.returncode, 2)
        self.assertNotIn(str(self.root), p.stderr + p.stdout)

    def test_cli_missing_input_incomplete(self):
        p = self.run_cli("--manifest", "absent.json", self.app, "--json")
        self.assertEqual(p.returncode, 2)
        self.assertEqual(json.loads(p.stdout)["checked_files"], 0)
        self.assertNotIn("absent", p.stdout + p.stderr)

    def test_cli_rejects_extra_file_without_disclosing_name(self):
        marker = "synthetic-unreviewed"
        (self.app / (marker + ".img")).write_bytes(b"test only")
        before = snapshot(self.root)
        p = self.run_cli("--manifest", self.file, self.app, "--json")
        self.assertEqual(p.returncode, 1)
        self.assertEqual(json.loads(p.stdout)["exit"], 1)
        self.assertNotIn(marker, p.stdout + p.stderr)
        self.assertNotIn(str(self.root), p.stdout + p.stderr)
        self.assertEqual(before, snapshot(self.root))

    def test_unapproved_file_rejected_before_reading_payloads(self):
        for name in ("example.rom", "example.IMG", "ghost.Bin", "state.sav", ".env",
                     "firmware.png", "extra.wav", "unknown.json", "archive.zip", ".DS_Store"):
            with self.subTest(name=name), tempfile.TemporaryDirectory(dir=self.root) as tmp:
                f = self.app / check.SKINS / name
                f.write_bytes(b"synthetic")
                try:
                    with mock.patch.object(check, "check_payload",
                                           side_effect=AssertionError("读入了未批准目录")):
                        self.blocked()
                finally:
                    f.rename(Path(tmp) / "probe")

    def test_empty_snapshot_subdirectory_rejected(self):
        (self.app / check.RES / "snapshots").mkdir()
        self.blocked()

    def test_approved_name_contains_restricted_marker(self):
        for name in ("debug.rom.png", "snapshot.png", "boot1.png", "desk.TNO.png",
                     "api_key.png", "secret.png", "firmware.png", "local.env.png",
                     "cache.db.png", "bundle.pkg.png", "archive.tar.png"):
            with self.subTest(name=name), self.assertRaises(check.Rejected):
                check.category(check.SKINS + name)

    def test_manifest_traversal_or_duplicate_names(self):
        for name in ("../outside.png", "missing/other.png", ".hidden.png",
                     "panel\\2.png", "/abs.png", "bad\nname.png", "panel..png"):
            with self.subTest(name=name), self.assertRaises(check.Rejected):
                check.category(check.SKINS + name)
        self.file.write_text('{"schema":1,"schema":1}', encoding="utf-8")
        self.blocked()

    def test_manifest_case_collision(self):
        files = self.review["files"]
        files[check.SKINS + "PANEL 0.png"] = files.pop(check.SKINS + "panel 1.png")
        self.save()
        self.blocked()

    def test_incomplete_baseline(self):
        self.review["files"].pop(check.ICON)
        self.save()
        self.blocked()

    def test_missing_file(self):
        (self.app / check.ICON).rename(self.root / "moved")
        self.blocked()

    def test_unreviewed_bytes_using_an_approved_name(self):
        (self.app / check.SKINS / "map0.json").write_bytes(b"{}")
        self.blocked()

    def test_policy_applies_even_if_manifest_rewritten(self):
        p = check.SKINS + "panel 1.png"
        self.put(p, b"not an image")
        self.save()
        self.blocked()

    def test_invalid_json(self):
        self.put(check.SKINS + "map3.json", b'{"x":1,"x":2}')
        self.save()
        self.blocked()

    def test_invalid_plist(self):
        self.put(check.PLIST, b'<?xml version="1.0"?><plist>')
        self.save()
        self.blocked()

    def test_identity_and_version(self):
        self.info["CFBundleShortVersionString"] = "0.0.0"
        self.put(check.PLIST, plistlib.dumps(self.info))
        self.save()
        self.blocked()

    def test_wrong_executable_role(self):
        (self.app / check.EXE).chmod(0o644)
        self.blocked()

    def test_executable_requires_owner_execute(self):
        target = self.app / check.EXE
        for mode in (0o641, 0o654):
            with self.subTest(mode=oct(mode)):
                target.chmod(mode)
                self.blocked()

    def test_special_permission_on_manifest(self):
        self.file.chmod(0o1600)
        self.blocked()

    def test_special_permission_on_resource(self):
        (self.app / check.ICON).chmod(0o1644)
        self.blocked()

    def test_special_permission_on_bundle(self):
        self.app.chmod(0o1755)
        self.blocked()

    def test_special_permission_on_subdirectory(self):
        (self.app / "Contents").chmod(0o1755)
        self.blocked()

    def test_external_write_permissions(self):
        (self.app / check.ICON).chmod(0o666)
        self.blocked()

    def test_empty_signature_manifest(self):
        self.put(check.SEAL, plistlib.dumps({}))
        self.save()
        self.blocked()

    def test_invalid_architecture(self):
        self.put(check.EXE, b"not an executable")
        self.save()
        self.blocked()

    def test_bundle_root_link(self):
        old = self.app.rename(self.root / "old")
        self.app.symlink_to(old, target_is_directory=True)
        self.blocked()

    def test_link_in_ancestor(self):
        alias = self.root / "linked"
        alias.symlink_to(self.root, target_is_directory=True)
        with self.assertRaises(check.Rejected):
            check.verify(alias / self.app.name, self.file)

    def test_approval_list_in_app(self):
        self.file = self.file.rename(self.app / "reviewed.json")
        self.blocked()

    def test_untrusted_permissions_on_review(self):
        self.file.chmod(0o666)
        self.blocked()

    def test_invalid_digest_format(self):
        self.review["files"][check.PLIST] = "placeholder"
        self.save()
        self.blocked()

    def test_directory_link_inside_bundle(self):
        d = self.app / check.SOUNDS
        original = d.rename(self.root / "moved-directory")
        d.symlink_to(original, target_is_directory=True)
        self.blocked()

    def test_linked_approval_list(self):
        old = self.file.rename(self.root / "real-list.json")
        self.file.symlink_to(old)
        self.blocked()

    def test_symlink_at_approved_leaf(self):
        icon = self.app / check.ICON
        old = icon.rename(self.root / "external")
        icon.symlink_to(old)
        self.blocked()

    def test_hardlink_at_approved_leaf(self):
        os.link(self.app / check.ICON, self.root / "copy")
        self.blocked()

    def test_special_file_rejected_without_open(self):
        icon = self.app / check.ICON
        icon.rename(self.root / "moved")
        os.mkfifo(icon)
        self.blocked()

    def test_size_limit_without_large_file(self):
        with mock.patch.object(check, "MAX_TOTAL", 18):
            self.blocked()

    def test_concurrent_change(self):
        original = check.check_payload
        touched = False

        def simulate(path, data, version):
            nonlocal touched
            original(path, data, version)
            if not touched:
                touched = True
                (self.app / path).write_bytes(b"synthetic replacement")

        with mock.patch.object(check, "check_payload", side_effect=simulate):
            self.blocked()
        self.assertTrue(touched)


if __name__ == "__main__":
    unittest.main(verbosity=2)
