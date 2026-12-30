from concurrent.futures import ThreadPoolExecutor
import importlib.util
import json
from pathlib import Path
import stat
import tempfile
import unittest


spec = importlib.util.spec_from_file_location(
    "openchamber_prepare", Path(__file__).with_name("prepare.py")
)
prepare = importlib.util.module_from_spec(spec)
spec.loader.exec_module(prepare)


class PrepareTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.directory = Path(self.temp.name) / "openchamber"

    def test_first_run_enables_shared_service_and_creates_private_password(self):
        prepare.prepare(self.directory)
        settings = json.loads((self.directory / "settings.json").read_text())
        password = self.directory / "ui-password"
        self.assertTrue(settings["useGlobalOpenCodeService"])
        self.assertGreaterEqual(len(password.read_text().strip()), 32)
        self.assertEqual(stat.S_IMODE(password.stat().st_mode), 0o600)

    def test_existing_settings_and_password_are_preserved(self):
        self.directory.mkdir()
        settings = self.directory / "settings.json"
        settings.write_text('{"useGlobalOpenCodeService":true,"projects":[{"name":"keep"}]}')
        password = self.directory / "ui-password"
        password.write_text("a-existing-private-password")
        password.chmod(0o600)
        before = settings.read_bytes()
        prepare.prepare(self.directory)
        self.assertEqual(settings.read_bytes(), before)
        self.assertEqual(password.read_text(), "a-existing-private-password")

    def test_concurrent_first_runs_publish_complete_files(self):
        with ThreadPoolExecutor(max_workers=8) as executor:
            list(executor.map(prepare.prepare, [self.directory] * 8))
        settings = json.loads((self.directory / "settings.json").read_text())
        self.assertTrue(settings["useGlobalOpenCodeService"])
        self.assertGreaterEqual(len((self.directory / "ui-password").read_text().strip()), 32)
        self.assertEqual(
            {item.name for item in self.directory.iterdir()},
            {"settings.json", "ui-password"},
        )

    def test_disabled_shared_service_fails_without_modifying_settings(self):
        self.directory.mkdir()
        settings = self.directory / "settings.json"
        settings.write_text('{"useGlobalOpenCodeService":false,"keep":1}')
        before = settings.read_bytes()
        with self.assertRaisesRegex(ValueError, "shared OpenCode service"):
            prepare.prepare(self.directory)
        self.assertEqual(settings.read_bytes(), before)

    def test_malformed_settings_are_not_overwritten(self):
        self.directory.mkdir()
        settings = self.directory / "settings.json"
        settings.write_text("{not json")
        with self.assertRaises(ValueError):
            prepare.prepare(self.directory)
        self.assertEqual(settings.read_text(), "{not json")

    def test_missing_shared_service_setting_is_rejected(self):
        self.directory.mkdir()
        settings = self.directory / "settings.json"
        settings.write_text('{"projects":[]}')
        with self.assertRaisesRegex(ValueError, "shared OpenCode service"):
            prepare.prepare(self.directory)
        self.assertEqual(settings.read_text(), '{"projects":[]}')

    def test_password_with_unsafe_permissions_is_rejected(self):
        self.directory.mkdir()
        password = self.directory / "ui-password"
        password.write_text("private-password")
        password.chmod(0o644)
        with self.assertRaisesRegex(ValueError, "permissions"):
            prepare.prepare(self.directory)
        self.assertEqual(password.read_text(), "private-password")

    def test_symlink_password_is_rejected(self):
        self.directory.mkdir()
        target = self.directory / "other-file"
        target.write_text("keep")
        (self.directory / "ui-password").symlink_to(target)
        with self.assertRaisesRegex(ValueError, "regular file"):
            prepare.prepare(self.directory)
        self.assertEqual(target.read_text(), "keep")

    def test_empty_password_is_rejected_without_replacement(self):
        self.directory.mkdir()
        password = self.directory / "ui-password"
        password.write_text("\n")
        password.chmod(0o600)
        with self.assertRaisesRegex(ValueError, "must not be empty"):
            prepare.prepare(self.directory)
        self.assertEqual(password.read_text(), "\n")


if __name__ == "__main__":
    unittest.main()
