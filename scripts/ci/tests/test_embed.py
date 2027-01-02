"""Embedded command checks for the Xcode build phase."""

import os
import stat
import subprocess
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
        (self.srcroot / "cli" / "rust" / "src").mkdir(parents=True)
        (self.srcroot / "cli" / "rust" / "src" / "main.rs").write_text("fn main() {}\n")
        hash_script = self.srcroot / "cli" / "source-hash.sh"
        hash_script.write_text((ROOT / "cli" / "source-hash.sh").read_text())
        hash_script.chmod(0o755)
        self.build_dir.mkdir()
        self.destination = self.build_dir / "Holeberry.app/Contents/Helpers/holeberry"
        self.stub("codesign", "exit 0\n")

    def command_path(self, kind):
        return self.srcroot / "cli" / "build" / kind / "holeberry"

    def current_hash(self):
        result, _ = self.run_command(
            ["/bin/bash", str(self.srcroot / "cli" / "source-hash.sh")]
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        return result.stdout.strip()

    def write_source_hash(self, kind, value=None):
        path = self.command_path(kind).with_name("source-hash")
        path.parent.mkdir(parents=True, exist_ok=True)
        if value is None:
            value = self.current_hash()
        path.write_text(value + "\n")
        return path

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
        self.write_source_hash(kind)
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
            command = self.command_path(kind)
            for path in (command, command.with_name("source-hash")):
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
        self.assertEqual(result.stdout + result.stderr, "")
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

    def test_matching_source_hash_embeds_without_a_message(self):
        release = self.write_command("release")
        self.write_source_hash("release")
        result, calls = self.run_embed()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(result.stdout + result.stderr, "")
        self.assertEqual(self.destination.read_bytes(), release.read_bytes())
        self.assertEqual(calls.splitlines(), [self._expected_codesign_call()])

    def test_debug_warns_and_embeds_when_source_hash_is_different_or_missing(self):
        for case in ("different", "missing"):
            with self.subTest(case=case):
                self.clear_sources()
                test = self.write_command("test")
                hash_path = self.command_path("test").with_name("source-hash")
                if case == "different":
                    self.write_source_hash("test", "0" * 64)
                else:
                    hash_path.unlink()
                result, calls = self.run_embed(CONFIGURATION="Debug")
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                self.assertEqual(result.stdout, "")
                self.assertEqual(
                    result.stderr,
                    "warning: The holeberry command is out of date. Run: just cli-test\n",
                )
                self.assertEqual(self.destination.read_bytes(), test.read_bytes())
                self.assertEqual(calls.splitlines(), [self._expected_codesign_call()])

    def test_signed_release_fails_and_removes_command_when_source_hash_is_different_or_missing(self):
        for case in ("different", "missing"):
            with self.subTest(case=case):
                self.clear_sources()
                self.write_command("release")
                hash_path = self.command_path("release").with_name("source-hash")
                if case == "different":
                    self.write_source_hash("release", "0" * 64)
                else:
                    hash_path.unlink()
                self.destination.parent.mkdir(parents=True, exist_ok=True)
                self.destination.write_text("old copy")
                self.destination.chmod(0o755)
                result, calls = self.run_embed()
                self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
                self.assertEqual(result.stdout, "")
                self.assertEqual(
                    result.stderr,
                    "error: The holeberry command is out of date. Run: just cli-build\n",
                )
                self.assertEqual(calls, "")
                self.assertFalse(self.destination.exists())

    def test_unsigned_build_copies_without_signing(self):
        release = self.write_command("release")
        result, calls = self.run_embed(CODE_SIGNING_ALLOWED="NO")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.destination.read_bytes(), release.read_bytes())
        self.assertEqual(calls, "")


class SourceHashTests(SandboxMixin, unittest.TestCase):
    def make_checkout(self, relative):
        checkout = self.temp / relative
        cli = checkout / "cli"
        cli.mkdir(parents=True)
        script = cli / "source-hash.sh"
        script.write_text((ROOT / "cli" / "source-hash.sh").read_text())
        script.chmod(0o755)
        rust = cli / "rust"
        (rust / "src").mkdir(parents=True)
        (rust / "Cargo.toml").write_text('[package]\nname = "holeberry"\n')
        (rust / "src" / "main.rs").write_text("fn main() {}\n")
        return checkout

    def run_hash(self, checkout, cwd=None):
        result = subprocess.run(
            ["/bin/bash", str(checkout / "cli" / "source-hash.sh")],
            cwd=cwd or checkout,
            text=True,
            capture_output=True,
            check=False,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        return result.stdout.strip()

    def test_hash_is_same_from_any_directory_and_checkout_path(self):
        first_checkout = self.make_checkout("checkout one")
        second_checkout = self.make_checkout("other checkout/two")
        expected = self.run_hash(first_checkout)
        self.assertRegex(expected, r"^[0-9a-f]{64}$")
        self.assertEqual(self.run_hash(first_checkout, cwd=self.temp), expected)
        self.assertEqual(self.run_hash(first_checkout, cwd=first_checkout / "cli/rust"), expected)
        self.assertEqual(self.run_hash(second_checkout), expected)

    def test_hash_uses_content_and_relative_paths_only(self):
        checkout = self.make_checkout("repo")
        rust = checkout / "cli" / "rust"
        main = rust / "src" / "main.rs"
        initial = self.run_hash(checkout)

        os.utime(main, (1, 1))
        self.assertEqual(self.run_hash(checkout), initial)

        target = rust / "target" / "debug"
        target.mkdir(parents=True)
        (target / "holeberry").write_text("one")
        self.assertEqual(self.run_hash(checkout), initial)
        (target / "holeberry").write_text("two")
        self.assertEqual(self.run_hash(checkout), initial)

        (rust / "src" / ".DS_Store").write_text("junk")
        self.assertEqual(self.run_hash(checkout), initial)

        main.write_text("fn main() { println!(); }\n")
        content_changed = self.run_hash(checkout)
        self.assertNotEqual(content_changed, initial)

        added = rust / "src" / "extra.rs"
        added.write_text("fn extra() {}\n")
        after_add = self.run_hash(checkout)
        self.assertNotEqual(after_add, content_changed)

        added.rename(rust / "src" / "renamed.rs")
        after_rename = self.run_hash(checkout)
        self.assertNotEqual(after_rename, after_add)


if __name__ == "__main__":
    unittest.main()
