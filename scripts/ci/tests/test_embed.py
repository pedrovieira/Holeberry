"""Embedded command checks for the Xcode build phase."""

import stat
import unittest

from test_release import ROOT, SandboxMixin

EMBED = ROOT / "cli" / "embed.sh"
IDENTITY = "Developer ID Application: Test Identity"


class EmbedTests(SandboxMixin, unittest.TestCase):
    def setUp(self):
        super().setUp()
        self.srcroot = self.temp / "Source Root"
        self.build_dir = self.temp / "Build Output"
        self.srcroot.mkdir()
        self.build_dir.mkdir()
        self.destination = self.build_dir / "Holeberry.app/Contents/Helpers/holeberry"
        self.stub("codesign", "exit 0\n")

    def command_path(self, kind):
        return self.srcroot / "cli" / "build" / kind / "holeberry"

    def write_command(self, kind, version="1.6.0", exit_code=0):
        path = self.command_path(kind)
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(
            "#!/bin/bash\n"
            f"# {kind} command\n"
            'if [ "$1" = "--version" ]; then\n'
            f'  echo "holeberry {version}"\n'
            f"  exit {exit_code}\n"
            "fi\n"
            "exit 1\n"
        )
        path.chmod(0o755)
        return path

    def run_embed(self, **env):
        values = {
            "CONFIGURATION": "Release",
            "CODE_SIGNING_ALLOWED": "YES",
            "EXPANDED_CODE_SIGN_IDENTITY": IDENTITY,
            "MARKETING_VERSION": "1.6.0",
            "SRCROOT": str(self.srcroot),
            "TARGET_BUILD_DIR": str(self.build_dir),
            "CONTENTS_FOLDER_PATH": "Holeberry.app/Contents",
        }
        values.update(env)
        return self.run_command(["/bin/bash", str(EMBED)], **values)

    def clear_sources(self):
        for kind in ("test", "release"):
            path = self.command_path(kind)
            if path.exists():
                path.unlink()

    def _expected_codesign_call(self):
        return (
            "--force --options runtime --timestamp=none "
            "--identifier me.pedrovieira.holeberry.cli "
            f"--sign {IDENTITY} {self.destination}"
        )

    def test_signed_release_copies_and_signs(self):
        release = self.write_command("release")
        result, calls = self.run_embed()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.destination.read_bytes(), release.read_bytes())
        self.assertEqual(stat.S_IMODE(self.destination.stat().st_mode), 0o755)
        self.assertEqual(calls.splitlines(), [self._expected_codesign_call()])

    def test_debug_copies_the_test_command(self):
        release = self.write_command("release")
        test = self.write_command("test")
        self.assertNotEqual(release.read_bytes(), test.read_bytes())
        result, calls = self.run_embed(CONFIGURATION="Debug")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.destination.read_bytes(), test.read_bytes())
        self.assertEqual(calls.splitlines(), [self._expected_codesign_call()])

    def test_signed_release_fails_without_a_usable_command(self):
        for case in ("missing", "other version", "failing version", "test only"):
            with self.subTest(case=case):
                self.clear_sources()
                if self.destination.exists():
                    self.destination.unlink()
                if case == "other version":
                    self.write_command("release", version="9.9.9")
                elif case == "failing version":
                    self.write_command("release", exit_code=1)
                elif case == "test only":
                    self.write_command("test")
                result, _ = self.run_embed()
                output = result.stdout + result.stderr
                self.assertEqual(result.returncode, 1, output)
                self.assertTrue(
                    any(
                        line.startswith("error:") and "just cli-build" in line
                        for line in output.splitlines()
                    ),
                    output,
                )
                self.assertFalse(self.destination.exists())

    def test_debug_and_unsigned_builds_warn(self):
        cases = [
            ("signed Debug", {"CONFIGURATION": "Debug"}, "just cli-test"),
            ("unsigned Release", {"CODE_SIGNING_ALLOWED": "NO"}, "just cli-build"),
            (
                "Release with empty identity",
                {"EXPANDED_CODE_SIGN_IDENTITY": ""},
                "just cli-build",
            ),
        ]
        for name, env, command in cases:
            with self.subTest(case=name):
                self.clear_sources()
                self.destination.parent.mkdir(parents=True, exist_ok=True)
                self.destination.write_text("old copy")
                self.destination.chmod(0o755)
                result, _ = self.run_embed(**env)
                output = result.stdout + result.stderr
                self.assertEqual(result.returncode, 0, output)
                self.assertTrue(
                    any(
                        line.startswith("warning:") and command in line
                        for line in output.splitlines()
                    ),
                    output,
                )
                self.assertFalse(self.destination.exists())
        with self.subTest(case="Release with unset identity"):
            self.clear_sources()
            self.destination.parent.mkdir(parents=True, exist_ok=True)
            self.destination.write_text("old copy")
            self.destination.chmod(0o755)
            self.env.pop("EXPANDED_CODE_SIGN_IDENTITY", None)
            result, _ = self.run_command(
                ["/bin/bash", str(EMBED)],
                CONFIGURATION="Release",
                CODE_SIGNING_ALLOWED="YES",
                MARKETING_VERSION="1.6.0",
                SRCROOT=str(self.srcroot),
                TARGET_BUILD_DIR=str(self.build_dir),
                CONTENTS_FOLDER_PATH="Holeberry.app/Contents",
            )
            output = result.stdout + result.stderr
            self.assertEqual(result.returncode, 0, output)
            self.assertTrue(
                any(
                    line.startswith("warning:") and "just cli-build" in line
                    for line in output.splitlines()
                ),
                output,
            )
            self.assertFalse(self.destination.exists())

    def test_unsigned_build_copies_without_signing(self):
        release = self.write_command("release")
        result, calls = self.run_embed(CODE_SIGNING_ALLOWED="NO")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.destination.read_bytes(), release.read_bytes())
        self.assertEqual(calls, "")


if __name__ == "__main__":
    unittest.main()
