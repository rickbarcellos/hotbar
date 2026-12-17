"""Observe one managed trial through the verified Loopback handler."""

from dataclasses import dataclass
from hashlib import sha256
from io import BufferedReader, BytesIO
from threading import Condition
from time import monotonic_ns

FEED = "/appcast.xml"
ZIP = "/Hotbar.zip"
CONTACTS = ("offer", "retry", "install", "current")
HEADERS = {
    "host",
    "user-agent",
    "accept",
    "accept-language",
    "accept-encoding",
    "connection",
    "content-length",
    "cache-control",
    "pragma",
    "priority",
}


class Stop(Exception):
    pass


@dataclass
class Attempt:
    start: int
    action: str | None
    route: str = "unknown"
    outcome: str = "pending"
    end: int = 0
    dispatched: int = 0
    held: int = 0

    def complete(self):
        return self.outcome == "written"


class Meter:
    def __init__(self, feed_sha256, zip_sha256):
        self.plan = CONTACTS
        self.digests = {FEED: feed_sha256, ZIP: zip_sha256}
        self.attempts = []
        self.lock = Condition()
        self.window = None
        self.confirmed = None
        self.stopped = False

    def require(self, condition):
        if not condition or self.stopped:
            self.stopped = True
            self.lock.notify_all()
            raise Stop("receiver stopped")

    def begin(self, action):
        with self.lock:
            n = len(self.attempts)
            self.require(self.window is None and n < len(self.plan) and self.plan[n] == action)
            self.require(not n or self.attempts[-1].complete())
            self.window = action
            self.opened = monotonic_ns()
            self.confirmed = None

    def confirm(self, action, dispatched):
        with self.lock:
            self.require(self.window == action and self.confirmed is None)
            self.require(type(dispatched) is int and self.opened <= dispatched <= monotonic_ns())
            self.confirmed = dispatched
            self.lock.notify_all()

    def receive(self):
        with self.lock:
            attempt = Attempt(monotonic_ns(), self.window)
            self.attempts.append(attempt)
            return attempt

    def permit(self, attempt, path, files):
        with self.lock:
            self.require(attempt.action is not None and attempt.action == self.window)
            self.require(path == (ZIP if self.window == "install" else FEED))
            self.require(self.lock.wait_for(lambda: self.confirmed is not None or self.stopped, timeout=10))
            self.require(self.window == attempt.action and self.confirmed < attempt.start)
            self.require(
                set(files) == set(self.digests)
                and all(
                    type(files[name]) is bytes and sha256(files[name]).hexdigest() == digest
                    for name, digest in self.digests.items()
                )
            )
            attempt.dispatched = self.confirmed
            self.window = None

    def finish(self, attempt, outcome):
        with self.lock:
            attempt.outcome = outcome
            attempt.end = monotonic_ns()
            if not attempt.complete():
                self.stopped = True
                self.lock.notify_all()

    def close(self):
        with self.lock:
            self.require(self.window is None and tuple(a.action for a in self.attempts) == self.plan)
            self.require(all(a.complete() for a in self.attempts))
            self.stopped = True
            return tuple(self.attempts)


def observed(loopback, meter):
    class Handler(loopback):
        timeout = 10

        def __init__(self, *args):
            self.attempt = meter.receive()
            self.outcome = "interrupted"
            self.wrote = False
            try:
                super().__init__(*args)
                if self.wrote:
                    self.outcome = "written"
            except (OSError, Stop):
                pass
            finally:
                meter.finish(self.attempt, self.outcome)

        def handle(self):
            self.handle_one_request()

        def parse_request(self):
            fields = self.raw_requestline.split()
            target = fields[1].partition(b"?")[0] if len(fields) > 1 else b""
            self.attempt.route = {FEED.encode(): "feed", ZIP.encode(): "zip"}.get(target, "other")
            self.outcome = "rejected"
            headers = bytearray()
            while True:
                line = self.rfile.readline(8193)
                if not line.endswith(b"\r\n") or len(line) > 8192 or len(headers) + len(line) > 65536:
                    return False
                headers.extend(line)
                if line == b"\r\n":
                    break
            self.connection.settimeout(0)
            try:
                extra = self.rfile.peek(1)
            finally:
                self.connection.settimeout(self.timeout)
            if extra:
                meter.finish(meter.receive(), "rejected")
                return False
            stream = self.rfile
            with BufferedReader(BytesIO(headers)) as buffered:
                try:
                    self.rfile = buffered
                    if not super().parse_request():
                        return False
                finally:
                    self.rfile = stream
            names = [key.lower() for key in self.headers]
            if (
                self.path not in (FEED, ZIP)
                or self.request_version not in ("HTTP/1.0", "HTTP/1.1")
                or self.raw_requestline != f"GET {self.path} {self.request_version}\r\n".encode()
                or self.headers.defects
                or len(names) != len(set(names))
                or set(names) - HEADERS
                or self.headers.get("Host") != "127.0.0.1:41738"
                or self.headers.get("User-Agent") != "Hotbar"
                or self.headers.get("Content-Length", "0") != "0"
                or any("\n" in value or "\r" in value for value in self.headers.values())
            ):
                return False
            meter.permit(self.attempt, self.path, self.server.files)
            self.outcome = "interrupted"
            return True

        def do_GET(self):
            super().do_GET()
            self.wrote = True

        def log_error(self, *args):
            self.wrote = False

        def send_error(self, *args, **kwargs):
            self.outcome = "rejected"
            self.close_connection = True

    return Handler
