import os
import select
import shutil
import socket
import tempfile
import threading
import time

MODES = ("reply", "silent", "close", "drip", "no_newline", "no_read", "stale")
DRIP_INTERVAL_SECONDS = 0.05
KEEP_OPEN_SECONDS = 5.0
REQUEST_READ_LIMIT = 1024 * 1024


class StandInApp:
    """A local stand-in for the Holeberry app socket.

    reply is the reply line payload without the final newline, except that the
    reply mode adds one newline. reply can also be a function that receives the
    request bytes and returns the payload bytes or text. The no_newline mode
    sends the payload as given and closes the connection. The drip mode sends
    the payload with its newline one byte every 50 ms. The silent mode reads the
    request and sends nothing. The close mode accepts the connection and closes
    it at once. The no_read mode accepts the connection and does not read. The
    stale mode binds and listens, then closes the listener and keeps the socket
    file.
    """

    def __init__(self, reply, mode="reply"):
        if mode not in MODES:
            raise ValueError(f"unknown mode: {mode}")
        if callable(reply):
            self.reply = reply
        elif reply is None:
            self.reply = b""
        elif isinstance(reply, (bytes, bytearray)):
            self.reply = bytes(reply)
        else:
            raise TypeError("reply must be bytes or callable")
        self.mode = mode
        self.socket_path = None
        self.received = []
        self.connection_count = 0
        self._stop = threading.Event()
        self._lock = threading.Lock()
        self._dir = None
        self._listener = None
        self._connection = None
        self._thread = None
        self._wake_read = None
        self._wake_write = None

    def __enter__(self):
        self._dir = tempfile.mkdtemp(prefix="hb-", dir="/tmp")
        self.socket_path = os.path.join(self._dir, "s")
        if len(self.socket_path.encode("utf-8")) > 103:
            shutil.rmtree(self._dir, ignore_errors=True)
            raise ValueError("socket path is longer than 103 bytes")
        self._listener = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self._listener.bind(self.socket_path)
        os.chmod(self.socket_path, 0o600)
        self._listener.listen(8)
        if self.mode == "stale":
            self._close_listener()
            return self
        self._listener.settimeout(0.05)
        self._wake_read, self._wake_write = os.pipe()
        self._thread = threading.Thread(target=self._serve, daemon=True)
        self._thread.start()
        return self

    def __exit__(self, exc_type, exc_value, traceback):
        self._stop.set()
        if self._wake_write is not None:
            try:
                os.write(self._wake_write, b"x")
            except OSError:
                pass
        self._close_connection()
        if self._thread is not None:
            self._thread.join(timeout=2.0)
            self._thread = None
        self._close_listener()
        for attribute in ("_wake_read", "_wake_write"):
            fd = getattr(self, attribute)
            setattr(self, attribute, None)
            if fd is not None:
                try:
                    os.close(fd)
                except OSError:
                    pass
        if self._dir is not None:
            shutil.rmtree(self._dir, ignore_errors=True)
            self._dir = None
        return False

    def finish(self):
        self._stop.set()
        if self._wake_write is not None:
            try:
                os.write(self._wake_write, b"x")
            except OSError:
                pass
        if self._thread is not None:
            self._thread.join(timeout=2.0)
            self._thread = None
        self._close_listener()
        with self._lock:
            return list(self.received), self.connection_count

    def _close_listener(self):
        listener = self._listener
        self._listener = None
        if listener is not None:
            try:
                listener.close()
            except OSError:
                pass

    def _close_connection(self):
        with self._lock:
            connection = self._connection
            self._connection = None
        if connection is not None:
            try:
                connection.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass
            try:
                connection.close()
            except OSError:
                pass

    def _serve(self):
        listener = self._listener
        if listener is None:
            return
        while not self._stop.is_set():
            descriptors = [listener]
            if self._wake_read is not None:
                descriptors.append(self._wake_read)
            try:
                readable, _unused, _unused2 = select.select(descriptors, [], [])
            except (OSError, ValueError):
                break
            if self._wake_read is not None and self._wake_read in readable:
                try:
                    os.read(self._wake_read, 64)
                except OSError:
                    pass
                continue
            if listener not in readable:
                continue
            try:
                connection, _address = listener.accept()
            except OSError:
                break
            with self._lock:
                self.connection_count += 1
                self._connection = connection
            try:
                self._handle_connection(connection)
            finally:
                with self._lock:
                    if self._connection is connection:
                        self._connection = None
                try:
                    connection.close()
                except OSError:
                    pass
        while True:
            try:
                readable, _unused, _unused2 = select.select([listener], [], [], 0)
            except (OSError, ValueError):
                break
            if not readable:
                break
            try:
                connection, _address = listener.accept()
            except OSError:
                break
            with self._lock:
                self.connection_count += 1
            try:
                connection.close()
            except OSError:
                pass

    def _handle_connection(self, connection):
        if self.mode == "close":
            return
        if self.mode == "no_read":
            self._stop.wait()
            return
        data = self._read_request(connection)
        with self._lock:
            self.received.append(data)
        if self.mode == "reply":
            payload = self._reply_payload(data)
            if self._send_bytes(connection, payload + b"\n"):
                self._wait_for_close(connection, KEEP_OPEN_SECONDS)
        elif self.mode == "no_newline":
            payload = self._reply_payload(data)
            self._send_bytes(connection, payload)
        elif self.mode == "drip":
            payload = self._reply_payload(data) + b"\n"
            for index in range(len(payload)):
                if self._stop.wait(DRIP_INTERVAL_SECONDS):
                    break
                self._send_bytes(connection, payload[index:index + 1])
        elif self.mode == "silent":
            self._wait_for_close(connection)

    def _reply_payload(self, request_data):
        if callable(self.reply):
            result = self.reply(request_data)
            if isinstance(result, str):
                result = result.encode("utf-8")
            if not isinstance(result, (bytes, bytearray)):
                raise TypeError("reply function must return bytes or text")
            return bytes(result)
        return self.reply

    def _read_request(self, connection):
        connection.settimeout(1.0)
        data = b""
        while True:
            if b"\n" in data:
                return data
            if len(data) >= REQUEST_READ_LIMIT:
                return data
            try:
                chunk = connection.recv(65536)
            except socket.timeout:  # noqa: UP041
                return data
            except OSError:
                return data
            if not chunk:
                return data
            data += chunk

    def _send_bytes(self, connection, payload):
        try:
            connection.sendall(payload)
        except OSError:
            return False
        return True

    def _wait_for_close(self, connection, timeout=None):
        connection.settimeout(0.05)
        deadline = None if timeout is None else time.monotonic() + timeout
        while not self._stop.is_set():
            if deadline is not None and time.monotonic() >= deadline:
                return
            try:
                chunk = connection.recv(4096)
            except socket.timeout:  # noqa: UP041
                continue
            except OSError:
                return
            if not chunk:
                return
