#!/usr/bin/python3
import argparse
import json
import math
import os
import shlex
import signal
import sys
import threading
import time
from datetime import datetime, timedelta

from stand_in_app import StandInApp

ACCESS_OFF_MESSAGE = "Agent access is off. Turn it on in Holeberry Settings > AI."
BAD_REQUEST_MESSAGE = "The request was not valid."
UNKNOWN_SERVER_MESSAGE = "That server was not found."
GRAVITY_UNSUPPORTED_MESSAGE = (
    "Gravity updates via API are not supported by Pi-hole v5"
)
MAX_REQUEST_LINE_BYTES = 65536

SERVER_HOME_ID = "9B2D7C11-0000-4000-8000-000000000001"
SERVER_OFFICE_ID = "9B2D7C11-0000-4000-8000-000000000002"

SERVERS = [
    {
        "id": SERVER_HOME_ID,
        "label": "Home",
        "type": "Pi-hole v6",
        "url": "https://192.168.1.2",
        "canUpdateGravity": True,
        "canUnblockDomains": True,
    },
    {
        "id": SERVER_OFFICE_ID,
        "label": "Office",
        "type": "Pi-hole v5",
        "url": "http://10.0.0.3",
        "canUpdateGravity": False,
        "canUnblockDomains": True,
    },
]

CLIENTS = [
    {
        "name": "MacBook-Pro",
        "ip": "192.168.1.42",
        "queries": 8420,
        "blocked": 43,
        "server": "Home",
    },
    {
        "name": "LGwebOSTV.lan",
        "ip": "192.168.1.40",
        "queries": 6240,
        "blocked": 2410,
        "server": "Home",
    },
    {
        "name": "LGwebOSTV.lan",
        "ip": "10.0.0.44",
        "queries": 1120,
        "blocked": 317,
        "server": "Office",
    },
    {
        "name": "iPhone",
        "ip": "192.168.1.41",
        "queries": 310,
        "blocked": 12,
        "server": "Home",
    },
    {
        "ip": "10.0.0.77",
        "queries": 140,
        "blocked": 21,
        "server": "Office",
    },
    {
        "name": "Office-Printer",
        "ip": "10.0.0.20",
        "queries": 95,
        "blocked": 8,
        "server": "Office",
    },
]

BLOCKED_ITEMS = [
    {
        "server": "Home",
        "domain": "ads.example.com",
        "minutes_ago": 2,
        "count": 42,
        "lastDevice": "LGwebOSTV.lan",
    },
    {
        "server": "Home",
        "domain": "tracker.example.net",
        "minutes_ago": 8,
        "count": 17,
        "lastDevice": "192.168.1.42",
    },
    {
        "server": "Office",
        "domain": "telemetry.example.org",
        "minutes_ago": 14,
        "count": 9,
        "lastDevice": "iPhone",
    },
    {
        "server": "Home",
        "domain": "doubleclick.example.com",
        "minutes_ago": 21,
        "count": 26,
        "lastDevice": "LGwebOSTV.lan",
    },
    {
        "server": "Office",
        "domain": "metrics.example.io",
        "minutes_ago": 33,
        "count": 5,
        "lastDevice": "Office-Printer",
    },
    {
        "server": "Office",
        "domain": "cdn-ads.example.com",
        "minutes_ago": 47,
        "count": 12,
        "lastDevice": "192.168.1.40",
    },
]


class RequestError(Exception):
    def __init__(self, code, message):
        super().__init__(message)
        self.code = code
        self.message = message


class StopFlag:
    def __init__(self):
        self.event = threading.Event()

    def handle(self, signum, frame):
        self.event.set()


def positive_seconds(text):
    try:
        value = float(text)
    except ValueError:
        raise argparse.ArgumentTypeError("must be a number") from None
    if not math.isfinite(value) or value <= 0:
        raise argparse.ArgumentTypeError("must be greater than 0")
    return value


def parse_args(argv):
    parser = argparse.ArgumentParser(
        description="Run a local stand-in app for trying the holeberry command."
    )
    parser.add_argument("--binary", required=True, help="path to the test binary")
    parser.add_argument("--dir", required=True, help="directory for the wrapper and log")
    parser.add_argument(
        "--access-off",
        action="store_true",
        help="answer every request with the accessOff error",
    )
    parser.add_argument(
        "--seconds",
        type=positive_seconds,
        default=1800.0,
        metavar="N",
        help="seconds to listen before stopping (default 1800)",
    )
    return parser.parse_args(argv)


def compact_json(value):
    return json.dumps(value, separators=(",", ":"), ensure_ascii=False).encode(
        "utf-8"
    )


def error_reply(code, message):
    return compact_json(
        {
            "version": 1,
            "ok": False,
            "error": {"code": code, "message": message},
        }
    )


def ok_reply(fields, problems=None):
    value = {
        "version": 1,
        "ok": True,
        "complete": True,
        "problems": [] if problems is None else problems,
    }
    for key in fields:
        value[key] = fields[key]
    return compact_json(value)


def is_int(value):
    return isinstance(value, int) and not isinstance(value, bool)


def format_duration(seconds):
    if seconds < 60:
        return f"{seconds}s"
    minutes = (seconds + 59) // 60
    hours = minutes // 60
    mins = minutes % 60
    if hours > 0:
        if mins > 0:
            return f"{hours}h{mins}m"
        return f"{hours}h"
    return f"{minutes}m"


class ServeState:
    def __init__(self, access_off):
        self.access_off = access_off
        self.pauses = {}
        self.allowed_domains = set()
        self.gravity_updated = (
            datetime.now().astimezone() - timedelta(days=2)
        ).replace(microsecond=0).isoformat()

    def respond(self, request_data):
        if self.access_off:
            return error_reply("accessOff", ACCESS_OFF_MESSAGE)
        request = self.parse_request(request_data)
        if request is None:
            return error_reply("badRequest", BAD_REQUEST_MESSAGE)
        try:
            return self.dispatch(request)
        except RequestError as error:
            return error_reply(error.code, error.message)

    def parse_request(self, request_data):
        if len(request_data) > MAX_REQUEST_LINE_BYTES:
            return None
        try:
            text = request_data.decode("utf-8")
            value = json.loads(text)
        except (UnicodeDecodeError, ValueError):
            return None
        if not isinstance(value, dict):
            return None
        version = value.get("version")
        if not is_int(version) or version != 1:
            return None
        command = value.get("command")
        if not isinstance(command, str):
            return None
        return value

    def dispatch(self, request):
        command = request["command"]
        if command == "servers":
            return self.handle_servers(request)
        if command == "status":
            return self.handle_status(request)
        if command == "stats":
            return self.handle_stats(request)
        if command == "blocked":
            return self.handle_blocked(request)
        if command == "clients":
            return self.handle_clients(request)
        if command == "pause":
            return self.handle_pause(request)
        if command == "resume":
            return self.handle_resume(request)
        if command == "unblock":
            return self.handle_unblock(request)
        if command == "updateGravity":
            return self.handle_update_gravity(request)
        raise RequestError("badRequest", BAD_REQUEST_MESSAGE)

    def find_server(self, server_id):
        wanted = server_id.lower()
        for server in SERVERS:
            if server["id"].lower() == wanted:
                return server
        return None

    def selected_servers(self, request):
        server_id = request.get("serverID")
        if server_id is None:
            return list(SERVERS)
        if not isinstance(server_id, str):
            raise RequestError("badRequest", BAD_REQUEST_MESSAGE)
        server = self.find_server(server_id)
        if server is None:
            raise RequestError("unknownServer", UNKNOWN_SERVER_MESSAGE)
        return [server]

    def pause_state(self, server_id):
        if server_id not in self.pauses:
            return None
        entry = self.pauses[server_id]
        if entry.get("no_end"):
            return {"no_end": True}
        now = time.monotonic()
        deadline = entry["deadline"]
        if now >= deadline:
            self.pauses.pop(server_id, None)
            return None
        remaining = math.ceil(deadline - now)
        remaining = max(remaining, 1)
        return {"no_end": False, "remaining": remaining}

    def duration_or_no_end(self, request):
        has_seconds = "seconds" in request
        has_no_end = "noEnd" in request
        if has_seconds == has_no_end:
            raise RequestError("badRequest", BAD_REQUEST_MESSAGE)
        if has_no_end:
            if request["noEnd"] is not True:
                raise RequestError("badRequest", BAD_REQUEST_MESSAGE)
            return True, None
        seconds = request["seconds"]
        if not is_int(seconds) or seconds < 1 or seconds > 86400:
            raise RequestError("badRequest", BAD_REQUEST_MESSAGE)
        return False, seconds

    def handle_servers(self, request):
        return ok_reply({"servers": SERVERS})

    def handle_status(self, request):
        selected = self.selected_servers(request)
        states = []
        paused_entries = []
        for server in selected:
            state = self.pause_state(server["id"])
            states.append(state)
            if state is not None:
                entry = {
                    "server": server["label"],
                    "serverID": server["id"],
                    "noEnd": state["no_end"],
                }
                if not state["no_end"]:
                    entry["remainingSeconds"] = state["remaining"]
                paused_entries.append(entry)
        if all(state is None for state in states):
            return ok_reply({"state": "active", "paused": []})
        if any(state is None for state in states):
            return ok_reply({"state": "partial", "paused": paused_entries})
        if any(state["no_end"] for state in states):
            return ok_reply({"state": "pausedNoEnd", "paused": paused_entries})
        remaining = max(state["remaining"] for state in states)
        return ok_reply(
            {
                "state": "paused",
                "remainingSeconds": remaining,
                "paused": paused_entries,
            }
        )

    def handle_stats(self, request):
        selected = self.selected_servers(request)
        labels = {server["label"] for server in selected}
        queries = 0
        blocked = 0
        for client in CLIENTS:
            if client["server"] in labels:
                queries += client["queries"]
                blocked += client["blocked"]
        if queries > 0:
            percentage = round(blocked * 100.0 / queries, 3)
        else:
            percentage = 0.0
        return ok_reply(
            {
                "window": "24h",
                "queries": queries,
                "blocked": blocked,
                "blockedPercentage": percentage,
                "gravityLastUpdated": self.gravity_updated,
            }
        )

    def handle_blocked(self, request):
        selected = self.selected_servers(request)
        labels = {server["label"] for server in selected}
        limit = request.get("limit", 20)
        if not is_int(limit) or limit < 1 or limit > 100:
            raise RequestError("badRequest", BAD_REQUEST_MESSAGE)
        now = datetime.now().astimezone().replace(microsecond=0)
        items = []
        for item in BLOCKED_ITEMS:
            if item["server"] not in labels:
                continue
            if len(items) >= limit:
                break
            moment = now - timedelta(minutes=item["minutes_ago"])
            items.append(
                {
                    "domain": item["domain"],
                    "lastBlocked": moment.isoformat(),
                    "count": item["count"],
                    "lastDevice": item["lastDevice"],
                }
            )
        return ok_reply({"window": "1h", "blocked": items})

    def handle_clients(self, request):
        selected = self.selected_servers(request)
        labels = {server["label"] for server in selected}
        rows = []
        for client in CLIENTS:
            if client["server"] not in labels:
                continue
            row = {}
            if "name" in client and client["name"] is not None:
                row["name"] = client["name"]
            row["ip"] = client["ip"]
            row["queries"] = client["queries"]
            row["blocked"] = client["blocked"]
            row["server"] = client["server"]
            rows.append(row)
        return ok_reply({"window": "24h", "clients": rows})

    def handle_pause(self, request):
        selected = self.selected_servers(request)
        no_end, seconds = self.duration_or_no_end(request)
        for server in selected:
            if no_end:
                self.pauses[server["id"]] = {"no_end": True}
            else:
                self.pauses[server["id"]] = {
                    "deadline": time.monotonic() + seconds
                }
        if no_end:
            message = "Blocking is paused with no end time."
        else:
            message = f"Blocking is paused for {format_duration(seconds)}."
        return ok_reply({"message": message})

    def handle_resume(self, request):
        selected = self.selected_servers(request)
        for server in selected:
            self.pauses.pop(server["id"], None)
        return ok_reply({"message": "Blocking is resumed."})

    def handle_unblock(self, request):
        self.selected_servers(request)
        domain = request.get("domain")
        if not isinstance(domain, str) or not domain:
            raise RequestError("badRequest", BAD_REQUEST_MESSAGE)
        no_end, seconds = self.duration_or_no_end(request)
        self.allowed_domains.add(domain)
        if no_end:
            message = f"Unblocked {domain}."
        else:
            message = f"Unblocked {domain} for {format_duration(seconds)}."
        return ok_reply({"message": message})

    def handle_update_gravity(self, request):
        selected = self.selected_servers(request)
        problems = []
        supported = False
        for server in selected:
            if server["canUpdateGravity"]:
                supported = True
                continue
            problems.append(
                {
                    "server": server["label"],
                    "serverID": server["id"],
                    "message": GRAVITY_UNSUPPORTED_MESSAGE,
                    "skipped": True,
                }
            )
        if not supported:
            raise RequestError("unsupported", GRAVITY_UNSUPPORTED_MESSAGE)
        self.gravity_updated = datetime.now().astimezone().replace(
            microsecond=0
        ).isoformat()
        return ok_reply({"message": "Gravity update started."}, problems)


def write_wrapper(directory, binary, socket_path):
    bin_dir = os.path.join(directory, "bin")
    os.makedirs(bin_dir, exist_ok=True)
    log_path = os.path.join(directory, "requests.log")
    with open(log_path, "w", encoding="utf-8"):
        pass
    script_path = os.path.join(bin_dir, "holeberry")
    lines = [
        "#!/bin/sh",
        "printf '%s\\n' \"$*\" >> " + shlex.quote(log_path),
        "HOLEBERRY_TEST_SOCKET=" + shlex.quote(socket_path),
        "export HOLEBERRY_TEST_SOCKET",
        "exec " + shlex.quote(binary) + " \"$@\"",
        "",
    ]
    with open(script_path, "w", encoding="utf-8") as handle:
        handle.write("\n".join(lines))
    os.chmod(script_path, 0o755)


def main(argv):
    options = parse_args(argv)
    directory = os.path.abspath(options.dir)
    binary = os.path.abspath(options.binary)
    stop = StopFlag()
    signal.signal(signal.SIGTERM, stop.handle)
    signal.signal(signal.SIGINT, stop.handle)
    state = ServeState(options.access_off)
    try:
        with StandInApp(state.respond, "reply") as app:
            write_wrapper(directory, binary, app.socket_path)
            print("ready", flush=True)
            deadline = time.monotonic() + options.seconds
            while not stop.event.is_set():
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    break
                stop.event.wait(min(remaining, 0.5))
    except OSError as exc:
        print("serve.py: " + str(exc), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
