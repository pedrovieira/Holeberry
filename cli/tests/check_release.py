#!/usr/bin/env python3
"""Checks a holeberry release binary."""

import argparse
import os
import re
import shutil
import subprocess
import sys
import tempfile

ARCHES = ("arm64", "x86_64")
FORBIDDEN_TEXT = b"HOLEBERRY_TEST_"


def run_command(argv, timeout=60):
    return subprocess.run(
        argv,
        capture_output=True,
        check=False,
        timeout=timeout,
    )


def decode(data):
    return data.decode("utf-8", "replace").strip()


def project_version():
    root = os.path.dirname(
        os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    )
    path = os.path.join(root, "project.yml")
    with open(path, "r", encoding="utf-8") as handle:
        content = handle.read()
    match = re.search(
        r'^\s*MARKETING_VERSION:\s*"([^"]+)"', content, re.MULTILINE
    )
    if not match:
        raise RuntimeError("MARKETING_VERSION not found in project.yml")
    return match.group(1)


def check_arches(binary, failures):
    result = run_command(["lipo", "-archs", binary])
    if result.returncode != 0:
        failures.append("lipo -archs failed: " + decode(result.stderr))
        return
    arches = decode(result.stdout).split()
    if len(arches) != 2 or sorted(arches) != sorted(ARCHES):
        failures.append(
            "architectures must be exactly arm64 and x86_64, got: "
            + " ".join(arches)
        )


def check_min_macos(binary, min_macos, failures):
    for arch in ARCHES:
        result = run_command(["otool", "-arch", arch, "-l", binary])
        if result.returncode != 0:
            failures.append(
                f"otool -l failed for {arch}: {decode(result.stderr)}"
            )
            continue
        versions = re.findall(
            r"^\s*minos\s+(\S+)\s*$",
            result.stdout.decode("utf-8", "replace"),
            re.MULTILINE,
        )
        if not versions:
            failures.append(f"{arch}: no minos load command found")
        elif any(version != min_macos for version in versions):
            failures.append(
                "{}: minos {}, expected {}".format(arch, ", ".join(versions), min_macos)
            )


def check_libraries(binary, failures):
    for arch in ARCHES:
        result = run_command(["otool", "-arch", arch, "-L", binary])
        if result.returncode != 0:
            failures.append(
                f"otool -L failed for {arch}: {decode(result.stderr)}"
            )
            continue
        libraries = []
        for line in result.stdout.decode("utf-8", "replace").splitlines():
            match = re.match(r"^\s+(\S.*?)\s+\(compatibility version", line)
            if match:
                libraries.append(match.group(1))
        if not libraries:
            failures.append(f"{arch}: no linked libraries found")
        for library in libraries:
            if not (
                library.startswith(("/usr/lib/", "/System/"))
            ):
                failures.append(f"{arch}: non-system library {library}")


def check_no_test_text(binary, failures):
    with open(binary, "rb") as handle:
        data = handle.read()
    if FORBIDDEN_TEXT in data:
        failures.append("binary contains HOLEBERRY_TEST_ text")


def check_runtime(binary, version, failures):
    temp_dir = tempfile.mkdtemp(prefix="hb-release-")
    try:
        copy_path = os.path.join(temp_dir, "holeberry")
        shutil.copy2(binary, copy_path)
        sign = run_command(
            ["codesign", "--force", "--options", "runtime", "--sign", "-", copy_path]
        )
        if sign.returncode != 0:
            failures.append("codesign failed: " + decode(sign.stderr))
            return
        expected = (f"holeberry {version}\n").encode()
        for arch in ARCHES:
            result = run_command(
                ["arch", "-" + arch, copy_path, "--version"], timeout=30
            )
            if result.returncode != 0:
                failures.append(
                    f"{arch}: signed copy exited {result.returncode}: {decode(result.stderr)}"
                )
            elif result.stdout != expected:
                failures.append(
                    "{}: --version printed {!r}, expected {!r}".format(
                        arch,
                        result.stdout.decode("utf-8", "replace"),
                        expected.decode("utf-8"),
                    )
                )
            elif result.stderr:
                failures.append(
                    f"{arch}: --version wrote stderr: {decode(result.stderr)}"
                )
    finally:
        shutil.rmtree(temp_dir, ignore_errors=True)


def main(argv):
    parser = argparse.ArgumentParser(description="Check a holeberry release binary.")
    parser.add_argument("binary")
    parser.add_argument("--min-macos", required=True)
    args = parser.parse_args(argv)
    binary = os.path.abspath(args.binary)
    if not os.path.isfile(binary):
        print(f"FAIL: binary not found: {binary}", file=sys.stderr)
        return 1
    try:
        version = project_version()
    except (OSError, RuntimeError) as exc:
        print(f"FAIL: {exc}", file=sys.stderr)
        return 1
    failures = []
    check_arches(binary, failures)
    check_min_macos(binary, args.min_macos, failures)
    check_libraries(binary, failures)
    check_no_test_text(binary, failures)
    check_runtime(binary, version, failures)
    if failures:
        for failure in failures:
            print("FAIL: " + failure, file=sys.stderr)
        return 1
    print(f"PASS: {binary}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
