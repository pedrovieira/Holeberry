import difflib
import glob
import json
import os
import re
import select
import shutil
import signal
import subprocess
import tempfile
import threading
import time

from stand_in_app import StandInApp

DEFAULT_PROCESS = "hb-no-such-proc-7f3a"
DEFAULT_TIMEOUT_MS = 3000
MAX_CASE_SECONDS = 5.0
REQUIRED_CASE_KEYS = ("name", "args", "request", "reply", "stdout", "stderr", "exit")
BAD_REPLY_TEXT = "Holeberry sent a reply that this command cannot read."
ACCESS_OFF_TEXT = "Agent access is off. Turn it on in Holeberry Settings > AI."
NOT_RUNNING_TEXT = "Holeberry is not running. Open it with: open -a Holeberry"


class HelperProcess:
    def __init__(self, name, executable):
        self.name = name
        self.executable = executable
        self._process = None

    def start(self):
        self._process = subprocess.Popen(
            [self.executable],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        time.sleep(0.15)
        if self._process.poll() is not None:
            raise RuntimeError(
                f"helper process exited early with code {self._process.returncode}"
            )
        return self

    def stop(self):
        process = self._process
        self._process = None
        if process is None:
            return
        if process.poll() is not None:
            return
        try:
            process.terminate()
        except OSError:
            pass
        try:
            process.wait(timeout=1.0)
        except subprocess.TimeoutExpired:
            try:
                process.kill()
            except OSError:
                pass
            try:
                process.wait(timeout=1.0)
            except subprocess.TimeoutExpired:
                pass


class AccessHelper:
    def __init__(self):
        self._lock = threading.Lock()
        self._dir = None
        self._programs = {}
        self._processes = []

    def program_executable(self, name):
        if len(name.encode("utf-8")) > 31:
            raise ValueError("helper process name must be 31 bytes or less")
        with self._lock:
            existing = self._programs.get(name)
            if existing is not None:
                return existing
            if self._dir is None:
                self._dir = tempfile.mkdtemp(prefix="hb-p-", dir="/tmp")
            source = os.path.join(self._dir, "p.c")
            executable = os.path.join(self._dir, name)
            with open(source, "w", encoding="utf-8") as handle:
                handle.write("#include <unistd.h>\nint main(void) { for (;;) pause(); }\n")
            compiled = subprocess.run(
                ["cc", "-o", executable, source],
                capture_output=True,
                check=False,
                timeout=10,
            )
            if compiled.returncode != 0:
                text = compiled.stderr.decode("utf-8", "replace").strip()
                raise RuntimeError("cc failed: " + text)
            self._programs[name] = executable
            return executable

    def start_process(self, name):
        executable = self.program_executable(name)
        process = HelperProcess(name, executable)
        with self._lock:
            self._processes.append(process)
        try:
            process.start()
        except Exception:
            self.stop_process(process)
            raise
        return process

    def stop_process(self, process):
        process.stop()
        with self._lock:
            try:
                self._processes.remove(process)
            except ValueError:
                pass

    def cleanup(self):
        with self._lock:
            processes = list(self._processes)
            self._processes = []
            directory = self._dir
            self._dir = None
            self._programs = {}
        for process in processes:
            process.stop()
        if directory is not None:
            shutil.rmtree(directory, ignore_errors=True)


VERSION_PLACEHOLDER = "{MARKETING_VERSION}"


def cases_directory():
    return os.path.join(os.path.dirname(os.path.abspath(__file__)), "cases")


def repository_root():
    return os.path.dirname(
        os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    )


def read_marketing_version():
    path = os.path.join(repository_root(), "project.yml")
    with open(path, "r", encoding="utf-8") as handle:
        for line in handle:
            match = re.match(r"^\s*MARKETING_VERSION:\s*(.*?)\s*$", line)
            if match is None:
                continue
            value = match.group(1)
            if len(value) >= 2 and value[0] in ("'", '"'):
                quote = value[0]
                end = value.find(quote, 1)
                if end != -1:
                    value = value[1:end]
            else:
                value = value.split("#", 1)[0].strip()
            if value:
                return value
    raise ValueError("MARKETING_VERSION not found in " + path)


def apply_marketing_version(case, version):
    stdout_value = case.get("stdout")
    if isinstance(stdout_value, str) and VERSION_PLACEHOLDER in stdout_value:
        case["stdout"] = stdout_value.replace(VERSION_PLACEHOLDER, version)


def apply_generated_arguments(case):
    domain_length = case.get("domain_length")
    if domain_length is None:
        return
    domain = "a" * int(domain_length)
    case["args"] = [
        arg.replace("{LONG_DOMAIN}", domain) for arg in case["args"]
    ]


def load_case_file(path):
    with open(path, "r", encoding="utf-8") as handle:
        data = json.load(handle)
    if not isinstance(data, dict):
        raise ValueError(f"{path}: case must be a JSON object")  # noqa: TRY004
    for key in REQUIRED_CASE_KEYS:
        if key not in data:
            raise ValueError(f"{path}: missing key {key}")
    if not isinstance(data["name"], str) or not data["name"]:
        raise ValueError(f"{path}: name must be a non-empty string")
    if not isinstance(data["args"], list):
        raise ValueError(f"{path}: args must be a list")  # noqa: TRY004
    for arg in data["args"]:
        if not isinstance(arg, str):
            raise ValueError(  # noqa: TRY004
                f"{path}: every arg must be a string"
            )
    if data["request"] is not None and not isinstance(data["request"], dict):
        raise ValueError(f"{path}: request must be an object or null")
    if data["reply"] is not None and not isinstance(data["reply"], dict):
        raise ValueError(f"{path}: reply must be an object or null")
    if data["stdout"] is not None and not isinstance(data["stdout"], str):
        raise ValueError(f"{path}: stdout must be a string or null")
    if data["stderr"] is not None and not isinstance(data["stderr"], str):
        raise ValueError(f"{path}: stderr must be a string or null")
    if isinstance(data["exit"], bool) or not isinstance(data["exit"], int):
        raise ValueError(  # noqa: TRY004
            f"{path}: exit must be an integer"
        )
    return data


def load_cases(filter_text=None):
    version = read_marketing_version()
    pattern = os.path.join(cases_directory(), "*.json")
    paths = sorted(glob.glob(pattern))
    cases = []
    needle = filter_text.lower() if filter_text else None
    for path in paths:
        case = load_case_file(path)
        apply_marketing_version(case, version)
        apply_generated_arguments(case)
        case["_file"] = os.path.basename(path)
        if needle is not None:
            haystack = (case["name"] + " " + case["_file"]).lower()
            if needle not in haystack:
                continue
        cases.append(case)
    return cases


def generate_clients_reply(count, long_name_length=None):
    clients = []
    for index in range(count):
        name = f"Device-{index:04d}.example.lan"
        if index == 0 and long_name_length is not None:
            name = "a" * int(long_name_length)
        clients.append(
            {
                "name": name,
                "ip": (
                    f"10.{(index // 65536) % 256}.{(index // 256) % 256}."
                    f"{index % 256}"
                ),
                "queries": 100000 - index,
                "blocked": index,
            }
        )
    reply = {
        "version": 1,
        "ok": True,
        "complete": True,
        "problems": [],
        "window": "24h",
        "clients": clients,
    }
    return json.dumps(reply, separators=(",", ":"), ensure_ascii=False).encode("utf-8")


def make_nested_reply(reply_object, depth):
    body = json.dumps(reply_object, separators=(",", ":"), ensure_ascii=False)
    if not body.endswith("}"):
        raise ValueError("reply object must serialize as a JSON object")
    nested = "[" * depth + "]" * depth
    line = body[:-1] + ',"deep":' + nested + "}"
    return line.encode("utf-8")


def make_exact_size_reply(reply_object, total_bytes):
    if total_bytes < 1:
        raise ValueError("target size is too small")
    base = dict(reply_object)
    base["pad"] = ""
    empty_line = json.dumps(base, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
    pad_length = total_bytes - 1 - len(empty_line)
    if pad_length < 0:
        raise ValueError("target size is too small")
    base["pad"] = "a" * pad_length
    line = json.dumps(base, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
    if len(line) != total_bytes - 1:
        raise ValueError("padded reply has the wrong size")
    return line


def build_reply_payload(case):
    if "raw_reply_hex" in case:
        return bytes.fromhex(case["raw_reply_hex"])
    if "raw_reply" in case:
        return case["raw_reply"].encode("utf-8")
    if "generate_clients" in case:
        return generate_clients_reply(
            int(case["generate_clients"]),
            case.get("long_name_length"),
        )
    reply = case.get("reply")
    if "reply_nesting" in case:
        if reply is None:
            raise ValueError("reply_nesting needs a reply object")
        return make_nested_reply(reply, int(case["reply_nesting"]))
    if "reply_exact_bytes" in case:
        if reply is None:
            raise ValueError("reply_exact_bytes needs a reply object")
        return make_exact_size_reply(reply, int(case["reply_exact_bytes"]))
    if reply is None:
        return b""
    return json.dumps(reply, separators=(",", ":"), ensure_ascii=False).encode("utf-8")


def build_command(binary, arch, args):
    command = []
    if arch:
        command.extend(["arch", "-" + arch])
    command.append(binary)
    command.extend(args)
    return command


def execute_command(command, env):
    start = time.monotonic()
    try:
        completed = subprocess.run(
            command,
            capture_output=True,
            check=False,
            env=env,
            timeout=MAX_CASE_SECONDS,
        )
    except subprocess.TimeoutExpired as exc:
        return {
            "timed_out": True,
            "elapsed": time.monotonic() - start,
            "stdout": exc.stdout or b"",
            "stderr": exc.stderr or b"",
            "returncode": None,
        }
    except OSError as exc:
        return {
            "spawn_error": f"{type(exc).__name__}: {exc}",
            "elapsed": time.monotonic() - start,
        }
    return {
        "timed_out": False,
        "elapsed": time.monotonic() - start,
        "stdout": completed.stdout,
        "stderr": completed.stderr,
        "returncode": completed.returncode,
    }


def read_first_line(fd, deadline):
    data = b""
    while True:
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            return None
        try:
            ready, _unused, _unused2 = select.select([fd], [], [], remaining)
        except OSError:
            return data
        if not ready:
            return None
        try:
            chunk = os.read(fd, 4096)
        except OSError:
            return data
        if not chunk:
            break
        data += chunk
        if b"\n" in data:
            break
    if b"\n" in data:
        return data[:data.index(b"\n") + 1]
    return data


def execute_pipe_head(command, env):
    start = time.monotonic()
    deadline = start + MAX_CASE_SECONDS
    try:
        proc = subprocess.Popen(
            command,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            env=env,
        )
    except OSError as exc:
        return {
            "spawn_error": f"{type(exc).__name__}: {exc}",
            "elapsed": time.monotonic() - start,
        }
    stdout_closed = False
    first_line = b""
    stderr_data = b""
    timed_out = False
    try:
        first_line = read_first_line(proc.stdout.fileno(), deadline)
        if first_line is None:
            timed_out = True
            proc.kill()
            proc.wait()
        else:
            try:
                proc.stdout.close()
            except OSError:
                pass
            stdout_closed = True
            remaining = max(0.0, deadline - time.monotonic())
            try:
                proc.wait(timeout=remaining)
            except subprocess.TimeoutExpired:
                timed_out = True
                proc.kill()
                proc.wait()
        if proc.stderr is not None:
            try:
                stderr_data = proc.stderr.read()
            except OSError:
                stderr_data = b""
            try:
                proc.stderr.close()
            except OSError:
                pass
        returncode = proc.returncode
    finally:
        if proc.poll() is None:
            try:
                proc.kill()
            except OSError:
                pass
            try:
                proc.wait(timeout=1.0)
            except subprocess.TimeoutExpired:
                pass
        if not stdout_closed and proc.stdout is not None:
            try:
                proc.stdout.close()
            except OSError:
                pass
        if proc.stderr is not None and not proc.stderr.closed:
            try:
                proc.stderr.close()
            except OSError:
                pass
    if timed_out:
        return {
            "timed_out": True,
            "elapsed": time.monotonic() - start,
            "first_line": first_line or b"",
            "stderr": stderr_data,
            "returncode": None,
        }
    return {
        "timed_out": False,
        "elapsed": time.monotonic() - start,
        "first_line": first_line or b"",
        "stderr": stderr_data,
        "returncode": returncode,
    }


def normalize_text(text):
    return " ".join(text.split())


def clip_text(text, limit=600):
    if len(text) <= limit:
        return text
    return text[:limit] + f"... ({len(text)} characters)"


def describe_text_difference(label, expected, actual):
    expected_text = expected.decode("utf-8", "replace")
    actual_text = actual.decode("utf-8", "replace")
    lines = [
        f"{label}: expected {clip_text(expected_text)!r}, got {clip_text(actual_text)!r}"
    ]
    if len(expected_text) <= 4000 and len(actual_text) <= 4000:
        diff = difflib.unified_diff(
            expected_text.splitlines(keepends=True),
            actual_text.splitlines(keepends=True),
            fromfile="expected " + label,
            tofile="actual " + label,
        )
        diff_text = "".join(list(diff)[:80]).rstrip("\n")
        if diff_text:
            lines.append(diff_text)
    return "\n".join(lines)


def signal_name(signum):
    try:
        return signal.Signals(signum).name
    except ValueError:
        return f"signal {signum}"


def json_strict_equal(left, right):
    if left is None or right is None:
        return left is None and right is None
    if isinstance(left, bool) or isinstance(right, bool):
        return isinstance(left, bool) and isinstance(right, bool) and left == right
    if isinstance(left, str) or isinstance(right, str):
        return isinstance(left, str) and isinstance(right, str) and left == right
    if isinstance(left, int) or isinstance(right, int):
        return isinstance(left, int) and isinstance(right, int) and left == right
    if isinstance(left, float) or isinstance(right, float):
        return isinstance(left, float) and isinstance(right, float) and left == right
    if isinstance(left, list) or isinstance(right, list):
        if not isinstance(left, list) or not isinstance(right, list):
            return False
        if len(left) != len(right):
            return False
        for index in range(len(left)):
            if not json_strict_equal(left[index], right[index]):
                return False
        return True
    if isinstance(left, dict) or isinstance(right, dict):
        if not isinstance(left, dict) or not isinstance(right, dict):
            return False
        if set(left.keys()) != set(right.keys()):
            return False
        for key in left:
            if not json_strict_equal(left[key], right[key]):
                return False
        return True
    return left == right


def check_request(case, received, connection_count, messages):
    expected = case.get("request")
    if case.get("no_connection") and connection_count != 0:
        messages.append(
            f"connection: expected no connection, got {connection_count}"
        )
        return
    if expected is None:
        if received:
            messages.append(f"request: expected no request data, got {received!r}")
        return
    if len(received) != 1:
        messages.append(
            "request: expected one request line, received"
            f" {len(received)} item(s): {received!r}"
        )
        return
    data = received[0]
    if not data.endswith(b"\n"):
        messages.append(f"request: missing final newline: {data!r}")
        return
    newline_count = data.count(b"\n")
    if newline_count != 1:
        messages.append(
            "request: expected exactly one newline, got"
            f" {newline_count}: {data!r}"
        )
        return
    try:
        text = data.decode("utf-8")
    except UnicodeDecodeError as exc:
        messages.append(f"request: not valid UTF-8: {exc}; bytes {data!r}")
        return
    try:
        actual = json.loads(text)
    except ValueError as exc:
        messages.append(f"request: not valid JSON: {exc}; line {text!r}")
        return
    if not json_strict_equal(actual, expected):
        expected_text = json.dumps(expected, sort_keys=True, ensure_ascii=False)
        actual_text = json.dumps(actual, sort_keys=True, ensure_ascii=False)
        messages.append(
            "request JSON differs:\n"
            f"  expected: {expected_text}\n"
            f"  got:      {actual_text}\n"
            f"  line:     {text!r}"
        )


def check_result(case, result, elapsed, received, connection_count, has_app, messages):
    if result.get("spawn_error"):
        messages.append("could not start command: " + result["spawn_error"])
        return
    if result.get("timed_out"):
        messages.append(
            "timed out after {:.2f}s (limit {:.1f}s)".format(result.get("elapsed", elapsed), MAX_CASE_SECONDS)
        )
        return
    if elapsed >= MAX_CASE_SECONDS:
        messages.append(
            f"case took {elapsed:.2f}s (limit under {MAX_CASE_SECONDS:.1f}s)"
        )
    returncode = result.get("returncode")
    if returncode is None:
        messages.append("command ended without an exit code")
        return
    negative = returncode < 0
    if negative:
        signum = -returncode
        allowed = case.get("allow_sigpipe") and signum == signal.SIGPIPE
        if not allowed:
            messages.append(
                f"ended by signal {signal_name(signum)} ({signum})"
            )
    else:
        if not case.get("exit_any"):
            if "exit_in" in case:
                if returncode not in case["exit_in"]:
                    messages.append(
                        "exit code: expected one of {}, got {}".format(list(case["exit_in"]), returncode)
                    )
            else:
                if returncode != case["exit"]:
                    messages.append(
                        "exit code: expected {}, got {}".format(case["exit"], returncode)
                    )
    if case.get("pipe_head"):
        actual_stdout = result.get("first_line", b"")
        expected_first_line = case.get("stdout_first_line")
        if expected_first_line is not None:
            expected_bytes = expected_first_line.encode("utf-8")
            if actual_stdout != expected_bytes:
                messages.append(
                    describe_text_difference("stdout first line", expected_bytes, actual_stdout)
                )
    else:
        actual_stdout = result.get("stdout", b"")
        expected_stdout = case.get("stdout")
        if expected_stdout is not None:
            expected_bytes = expected_stdout.encode("utf-8")
            if actual_stdout != expected_bytes:
                messages.append(
                    describe_text_difference("stdout", expected_bytes, actual_stdout)
                )
    if case.get("stdout_nonempty") and not actual_stdout:
        messages.append("stdout: expected non-empty output, got empty")
    if "stdout_max_bytes" in case:
        limit = case["stdout_max_bytes"]
        if len(actual_stdout) > limit:
            messages.append(
                f"stdout: got {len(actual_stdout)} bytes, limit is {limit}"
            )
    if case.get("stdout_contains"):
        actual_text = normalize_text(actual_stdout.decode("utf-8", "replace"))
        for phrase in case["stdout_contains"]:
            if normalize_text(phrase) not in actual_text:
                messages.append(f"stdout: missing text {phrase!r}")
    if "stdout_in" in case:
        allowed_outputs = [value.encode("utf-8") for value in case["stdout_in"]]
        if actual_stdout not in allowed_outputs:
            messages.append(
                "stdout: got {!r}, expected one of {!r}".format(
                    clip_text(actual_stdout.decode("utf-8", "replace")),
                    case["stdout_in"],
                )
            )
    actual_stderr = result.get("stderr", b"")
    expected_stderr = case.get("stderr")
    if expected_stderr is not None:
        expected_bytes = expected_stderr.encode("utf-8")
        if actual_stderr != expected_bytes:
            messages.append(
                describe_text_difference("stderr", expected_bytes, actual_stderr)
            )
    else:
        if case.get("stderr_nonempty") and not actual_stderr:
            messages.append("stderr: expected non-empty output, got empty")
        if "stderr_in" in case:
            allowed_errors = [value.encode("utf-8") for value in case["stderr_in"]]
            if actual_stderr not in allowed_errors:
                messages.append(
                    "stderr: got {!r}, expected one of {!r}".format(
                        clip_text(actual_stderr.decode("utf-8", "replace")),
                        case["stderr_in"],
                    )
                )
    if has_app:
        check_request(case, received, connection_count, messages)
    elif case.get("request") is not None:
        messages.append("case error: request expected without a stand-in app")


def run_case(binary, arch, case, access_helper):
    messages = []
    start = time.monotonic()
    env = dict(os.environ)
    process_helper = None
    app_context = None
    app = None
    socket_dir = None
    result = None
    received = []
    connection_count = 0
    try:
        env["HOLEBERRY_TEST_PROCESS"] = DEFAULT_PROCESS
        env["HOLEBERRY_TEST_TIMEOUT_MS"] = str(
            int(case.get("timeout_ms", DEFAULT_TIMEOUT_MS))
        )
        unset_home = bool(case.get("unset_home", False))
        if unset_home:
            env.pop("HOME", None)
            env.pop("HOLEBERRY_TEST_SOCKET", None)
        if case.get("process"):
            process_name = str(case["process"])
            env["HOLEBERRY_TEST_PROCESS"] = process_name
            process_helper = access_helper.start_process(process_name)
        if case.get("stand_in"):
            payload = build_reply_payload(case)
            mode = case.get("mode", "reply")
            app_context = StandInApp(payload, mode)
            app = app_context.__enter__()
            if case.get("socket_mode") is not None:
                os.chmod(app.socket_path, int(str(case["socket_mode"]), 8))
            if not unset_home:
                env["HOLEBERRY_TEST_SOCKET"] = app.socket_path
        elif not unset_home:
            socket_dir = tempfile.mkdtemp(prefix="hb-n-", dir="/tmp")
            env["HOLEBERRY_TEST_SOCKET"] = os.path.join(socket_dir, "s")
        command = build_command(binary, arch, case["args"])
        if case.get("pipe_head"):
            result = execute_pipe_head(command, env)
        else:
            result = execute_command(command, env)
        if app is not None:
            received, connection_count = app.finish()
    except Exception as exc:  # noqa: BLE001
        messages.append(f"runner error: {type(exc).__name__}: {exc}")
    finally:
        if app_context is not None:
            try:
                app_context.__exit__(None, None, None)
            except Exception:  # noqa: BLE001, S110
                pass
        if socket_dir is not None:
            shutil.rmtree(socket_dir, ignore_errors=True)
        if process_helper is not None:
            access_helper.stop_process(process_helper)
    elapsed = time.monotonic() - start
    if result is not None:
        command_elapsed = result.get("elapsed", elapsed)
        check_result(
            case,
            result,
            command_elapsed,
            received,
            connection_count,
            app is not None,
            messages,
        )
    return {
        "name": case["name"],
        "file": case.get("_file", ""),
        "passed": not messages,
        "messages": messages,
        "elapsed": elapsed,
    }
