#!/usr/bin/env python3
"""Check that the Holeberry command refuses a socket peer that is not Holeberry.

Usage: check_signature.py <release-binary> [--identity <codesigning identity>]
"""

import argparse
import concurrent.futures
import os
import platform
import shutil
import subprocess
import sys
import tempfile
import time

TEAM = "5UN5GTF749"
APP_IDENTIFIER = "me.pedrovieira.holeberry"
CLI_IDENTIFIER = "me.pedrovieira.holeberry.cli"
OTHER_IDENTIFIER = "com.example.other"
REQUEST = b'{"version":1,"command":"servers"}\n'
UNTRUSTED_MESSAGE = "The program that answered is not Holeberry. Nothing was sent.\n"
UNTRUSTED_REPLY_MESSAGE = "The reply did not come from Holeberry. The result is unknown.\n"
ARCHES = ["x86_64"] if platform.machine() == "x86_64" else ["arm64", "x86_64"]
READY_SECONDS = 5.0
CLIENT_SECONDS = 15.0
LISTENER_SECONDS = 10.0
CODESIGN_SECONDS = 30.0

# A listener with the right identifier and another team is not tested: it
# needs a second team certificate.
ROWS = [
    ("developer-id-right", 0, len(REQUEST), True, ""),
    ("developer-id-other-identifier", 3, 0, False, UNTRUSTED_MESSAGE),
    ("ad-hoc-listener", 3, 0, False, UNTRUSTED_MESSAGE),
    ("unsigned-listener", 3, 0, False, UNTRUSTED_MESSAGE),
    ("ad-hoc-command", 3, 0, False, UNTRUSTED_MESSAGE),
    ("adhoc-parent-replies", 3, len(REQUEST), False, UNTRUSTED_REPLY_MESSAGE),
]


def run_tool(args, timeout, env=None):
    return subprocess.run(
        args,
        capture_output=True,
        check=False,
        timeout=timeout,
        env=env,
    )


def decode(data):
    return data.decode("utf-8", "replace")


def find_identity():
    result = run_tool(["security", "find-identity", "-v", "-p", "codesigning"], CODESIGN_SECONDS)
    if result.returncode != 0:
        raise RuntimeError("security find-identity failed: " + decode(result.stderr))
    marker = "(" + TEAM + ")"
    for line in decode(result.stdout).splitlines():
        start = line.find('"')
        end = line.rfind('"')
        if start < 0 or end <= start:
            continue
        name = line[start + 1:end]
        if name.startswith("Developer ID Application:") and marker in name:
            return name
    raise RuntimeError("no Developer ID Application identity found for team " + TEAM)


def sign_file(path, identity, identifier, hardened):
    args = ["codesign", "--force"]
    if hardened:
        args.append("--options")
        args.append("runtime")
    args.extend([
        "--timestamp=none",
        "--identifier",
        identifier,
        "--sign",
        identity,
        path,
    ])
    try:
        result = run_tool(args, CODESIGN_SECONDS)
    except subprocess.TimeoutExpired:
        raise RuntimeError(
            "codesign timed out (possibly waiting for key access permission) for " + path
        ) from None
    if result.returncode != 0:
        raise RuntimeError(
            "codesign failed for " + path + ": " + decode(result.stderr) + decode(result.stdout)
        )


def compile_listener(source, output, arch, unsigned):
    args = ["clang", "-O2", "-Wall", "-Wextra"]
    if unsigned:
        args.append("-Wl,-no_adhoc_codesign")
    args.extend(["-arch", arch, "-o", output, source])
    result = run_tool(args, CODESIGN_SECONDS)
    if result.returncode != 0:
        raise RuntimeError(
            "clang failed for " + arch + ": " + decode(result.stderr) + decode(result.stdout)
        )
    if unsigned:
        check = run_tool(["codesign", "-dv", output], CODESIGN_SECONDS)
        if check.returncode == 0:
            raise RuntimeError("unsigned listener unexpectedly has a signature: " + output)


def copy_executable(source, destination):
    shutil.copy2(source, destination)
    os.chmod(destination, 0o755)


def wait_for_ready(ready_path, process, stderr_name):
    deadline = time.monotonic() + READY_SECONDS
    while time.monotonic() < deadline:
        if os.path.exists(ready_path):
            return
        if process.poll() is not None:
            err = decode(process.stderr.read())
            raise RuntimeError("listener exited before ready (" + stderr_name + "): " + err)
        time.sleep(0.01)
    raise RuntimeError("listener did not become ready: " + stderr_name)


def parse_received(output):
    lines = [line.strip() for line in decode(output).splitlines() if line.strip()]
    if not lines:
        raise RuntimeError("listener printed no byte count")
    try:
        return int(lines[-1])
    except ValueError:
        raise RuntimeError(
            "listener byte count is not an integer: " + repr(lines[-1])
        ) from None


def run_row(
    base,
    arch,
    slot,
    row_name,
    listener_path,
    listener_args,
    command_path,
    expected_exit,
    expected_bytes,
    accepted,
    expected_message,
):
    home = os.path.join(base, f"h{slot}")
    socket_dir = os.path.join(home, "Library", "Application Support", "Holeberry")
    os.makedirs(socket_dir, exist_ok=True)
    socket_path = os.path.join(socket_dir, "agent.sock")
    ready_path = socket_path + ".ready"
    label = arch + " " + row_name
    process = None
    try:
        process = subprocess.Popen(
            [listener_path] + listener_args + [socket_path],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
        )
        wait_for_ready(ready_path, process, label)

        env = dict(os.environ)
        env["HOME"] = home
        try:
            client = run_tool(["arch", "-" + arch, command_path, "servers"], CLIENT_SECONDS, env)
        except subprocess.TimeoutExpired:
            raise RuntimeError("command timed out for " + label) from None

        try:
            listener_out, listener_err = process.communicate(timeout=LISTENER_SECONDS)
        except subprocess.TimeoutExpired:
            process.kill()
            listener_out, listener_err = process.communicate()
            raise RuntimeError(
                f"listener timed out for {label}; client exit={client.returncode}"
                f" stderr={decode(client.stderr)!r}"
            ) from None
        if process.returncode != 0:
            raise RuntimeError(
                "listener failed for " + label + ": " + decode(listener_err) + decode(listener_out)
            )
        received = parse_received(listener_out)

        if client.returncode != expected_exit:
            raise RuntimeError(
                f"expected exit {expected_exit}, got {client.returncode} for {label};"
                f" stderr={decode(client.stderr)!r}"
            )
        if received != expected_bytes:
            raise RuntimeError(
                f"expected {expected_bytes} bytes received, got {received} for {label};"
                f" stderr={decode(client.stderr)!r}"
            )
        if accepted:
            if client.stderr != b"":
                raise RuntimeError("expected empty stderr for " + label + f", got {decode(client.stderr)!r}")
        else:
            if client.stdout != b"":
                raise RuntimeError("expected empty stdout for " + label + f", got {decode(client.stdout)!r}")
            if decode(client.stderr) != expected_message:
                raise RuntimeError(
                    f"unexpected stderr for {label}: {decode(client.stderr)!r}"
                )
        return (label, True, f"exit={client.returncode} received={received}")
    except Exception as exc:  # noqa: BLE001
        return (label, False, str(exc))
    finally:
        if process is not None and process.poll() is None:
            process.kill()
            try:
                process.communicate(timeout=2.0)
            except Exception:  # noqa: BLE001, S110
                pass


def prepare(base, binary, identity):
    source = os.path.join(os.path.dirname(os.path.abspath(__file__)), "signed_listener.c")
    if not os.path.isfile(source):
        raise RuntimeError("missing listener source: " + source)
    bin_dir = os.path.join(base, "bin")
    os.makedirs(bin_dir, exist_ok=True)

    compiled = {}
    for arch in ARCHES:
        output = os.path.join(bin_dir, "listener-raw-" + arch)
        compile_listener(source, output, arch, False)
        compiled[arch] = output
    unsigned_x86 = os.path.join(bin_dir, "listener-unsigned-x86_64")
    compile_listener(source, unsigned_x86, "x86_64", True)

    listeners = {}
    for arch in ARCHES:
        path = os.path.join(bin_dir, "listener-devid-right-" + arch)
        copy_executable(compiled[arch], path)
        sign_file(path, identity, APP_IDENTIFIER, True)
        listeners[("right", arch)] = path

        path = os.path.join(bin_dir, "listener-devid-other-" + arch)
        copy_executable(compiled[arch], path)
        sign_file(path, identity, OTHER_IDENTIFIER, True)
        listeners[("other", arch)] = path

        path = os.path.join(bin_dir, "listener-adhoc-" + arch)
        copy_executable(compiled[arch], path)
        sign_file(path, "-", APP_IDENTIFIER, False)
        listeners[("adhoc", arch)] = path

    commands = {}
    for arch in ARCHES:
        path = os.path.join(bin_dir, "command-devid-" + arch)
        copy_executable(binary, path)
        sign_file(path, identity, CLI_IDENTIFIER, True)
        commands[("devid", arch)] = path

        path = os.path.join(bin_dir, "command-adhoc-" + arch)
        copy_executable(binary, path)
        sign_file(path, "-", CLI_IDENTIFIER, False)
        commands[("adhoc", arch)] = path

    jobs = []
    slot = 0
    for arch in ARCHES:
        for row in ROWS:
            name, expected_exit, expected_bytes, accepted, expected_message = row
            listener_args = []
            if name == "developer-id-right":
                listener = listeners[("right", arch)]
                command = commands[("devid", arch)]
            elif name == "developer-id-other-identifier":
                listener = listeners[("other", arch)]
                command = commands[("devid", arch)]
            elif name == "ad-hoc-listener":
                listener = listeners[("adhoc", arch)]
                command = commands[("devid", arch)]
            elif name == "unsigned-listener":
                listener = unsigned_x86
                command = commands[("devid", arch)]
            elif name == "adhoc-parent-replies":
                listener = listeners[("adhoc", arch)]
                listener_args = ["--attack", listeners[("right", arch)]]
                command = commands[("devid", arch)]
            else:
                listener = listeners[("right", arch)]
                command = commands[("adhoc", arch)]
            jobs.append((
                arch,
                slot,
                name,
                listener,
                listener_args,
                command,
                expected_exit,
                expected_bytes,
                accepted,
                expected_message,
            ))
            slot += 1
    return jobs


def main():
    parser = argparse.ArgumentParser(description="Check the Holeberry peer signature check.")
    parser.add_argument("binary", help="release command binary to test")
    parser.add_argument("--identity", default=None, help="codesigning identity override")
    args = parser.parse_args()

    binary = os.path.abspath(args.binary)
    if not os.path.isfile(binary):
        print("binary not found: " + binary, file=sys.stderr)
        return 1
    if not os.access(binary, os.X_OK):
        print("binary is not executable: " + binary, file=sys.stderr)
        return 1

    base = tempfile.mkdtemp(prefix="hb-", dir="/tmp")
    try:
        identity = args.identity if args.identity is not None else find_identity()
        print("identity: " + identity)
        jobs = prepare(base, binary, identity)
        results = []
        with concurrent.futures.ThreadPoolExecutor(max_workers=len(jobs)) as pool:
            futures = []
            for job in jobs:
                futures.append(pool.submit(run_row, base, *job))
            for future in futures:
                results.append(future.result())
        failed = 0
        for label, ok, detail in results:
            status = "PASS" if ok else "FAIL"
            print(f"{status} {label}: {detail}")
            if not ok:
                failed += 1
        if failed:
            print(f"{failed} of {len(results)} checks failed", file=sys.stderr)
            return 1
        print(f"all {len(results)} checks passed")
        return 0
    except Exception as exc:  # noqa: BLE001
        print("error: " + str(exc), file=sys.stderr)
        return 1
    finally:
        shutil.rmtree(base, ignore_errors=True)


if __name__ == "__main__":
    sys.exit(main())
