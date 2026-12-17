"""One local, counted transaction. No cache, redirection, fallback route or CLI."""

from contextlib import contextmanager
from socketserver import TCPServer, ThreadingMixIn
from threading import Event, Thread, local
from time import monotonic_ns
from types import MappingProxyType

import rehearsal

from receiver import FEED, ZIP, Meter, Stop, observed


class Counted(Meter):
    def __init__(self, approved, payload):
        checked = approved.receiver(payload["Hotbar-19.zip"], payload["Hotbar.zip"], payload["appcast.xml"])
        super().__init__(checked.digests[FEED], checked.digests[ZIP])
        self.accepted = local()
        self.download_seen = 0
        self.released = 0

    def fail(self):
        with self.lock:
            self.stopped = True
            self.lock.notify_all()

    def accept(self):
        stamp = monotonic_ns()
        with self.lock:
            attempt = super().receive()
            attempt.start = stamp
            n = len(self.attempts)
            if (
                not self.window
                or n > len(self.plan)
                or self.plan[n - 1] != self.window
                or stamp <= self.opened
                or (n > 1 and not self.attempts[-2].complete())
            ):
                self.fail()
            return attempt

    def receive(self):
        attempt = getattr(self.accepted, "attempt", None)
        if attempt is None:
            return self.accept()
        del self.accepted.attempt
        return attempt

    def permit(self, attempt, path, files):
        super().permit(attempt, path, files)
        if path == ZIP:
            with self.lock:
                self.require(attempt.action == "install" and not self.released)
                attempt.held = monotonic_ns()
                self.lock.notify_all()
                self.require(self.lock.wait_for(lambda: self.released or self.stopped, timeout=10))
                self.require(attempt is self.attempts[-1] and attempt.held < self.download_seen < self.released)

    def release(self, observation):
        with self.lock:
            self.require(len(self.attempts) == 3 and not self.released and type(observation) is int)
            pending = self.attempts[-1]
            self.require(
                pending.action == "install"
                and pending.route == "zip"
                and not pending.end
                and 0 < pending.held < observation < monotonic_ns()
            )
            self.download_seen = observation
            self.released = monotonic_ns()
            self.lock.notify_all()

    def finish(self, attempt, outcome):
        with self.lock:
            super().finish(attempt, outcome)
            self.lock.notify_all()

    def wait_for(self, index, *, held=False):
        with self.lock:

            def reached():
                if len(self.attempts) != index:
                    return False
                last = self.attempts[-1]
                return bool(last.held) if held else last.complete()

            self.require(self.lock.wait_for(lambda: self.stopped or reached(), timeout=12))
            self.require(reached() and (not held or not self.released))

    def quiet(self, count):
        with self.lock:
            self.require(not self.lock.wait_for(lambda: self.stopped or len(self.attempts) != count, timeout=1))
            self.require(not self.window and all(a.complete() for a in self.attempts))


class Server(ThreadingMixIn, TCPServer):
    daemon_threads = False
    block_on_close = True
    allow_reuse_address = True

    def __init__(self, meter, files):
        self.meter = meter
        self.files = MappingProxyType(files)
        self.ready = Event()
        super().__init__(("127.0.0.1", 41738), observed(rehearsal.Loopback, meter))

    def get_request(self):
        connection, address = super().get_request()
        attempt = self.meter.accept()
        if address[0] != "127.0.0.1":
            self.meter.fail()
        return connection, (address, attempt)

    def finish_request(self, request, client_address):
        address, attempt = client_address
        self.meter.accepted.attempt = attempt
        super().finish_request(request, address)

    def service_actions(self):
        self.ready.set()

    def handle_error(self, request, client_address):
        self.meter.fail()

    def serve(self):
        try:
            self.serve_forever(poll_interval=0.02)
        except (OSError, ValueError):
            self.meter.fail()

    def drain(self):
        self.socket.setblocking(False)
        try:
            client, _ = self.get_request()
        except BlockingIOError:
            return
        client.close()
        self.meter.fail()
        raise Stop("late connection")


@contextmanager
def listening(meter, payload):
    files = {FEED: payload["appcast.xml"], ZIP: payload["Hotbar.zip"]}
    with Server(meter, files) as server:
        thread = Thread(target=server.serve)
        thread.start()
        good = False
        try:
            if not server.ready.wait(3) or not thread.is_alive():
                raise Stop("listener startup")
            yield
            if not thread.is_alive():
                raise Stop("listener coverage")
            good = True
        finally:
            if not good:
                meter.fail()
            server.shutdown()
            thread.join()
        server.drain()
