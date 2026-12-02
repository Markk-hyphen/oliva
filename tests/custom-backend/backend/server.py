"""The control backend's server (tests/custom-backend): a backend that is not PHP, honouring Oliva's
backend contract (docs/oliva/backend-contract.md). Oliva's CI gives birth to an app with
`./oliva init --backend=custom`, puts this backend in it, and runs `verify` and `conformance`.

- GET /health: liveness, JSON, no database, no auth.
- GET /api/ping: JSON. Any other /api path: the error envelope {"error": ..., "status": 404}.
- GET /_oliva/slow?ms=N: the draining probe, served only where /srv/oliva-probes exists (the staging
  and dev images): absent from prod by construction.
- SIGTERM: stop accepting, finish what is in flight, exit.
- Every request is logged on stderr (the contract's Logs clause).
- TRUSTED_HOSTS (a regex), when set, refuses another Host with 400; localhost always passes.
"""
import http.server
import json
import os
import re
import signal
import threading
import time

PROBES = os.path.exists("/srv/oliva-probes")
TRUSTED = os.environ.get("TRUSTED_HOSTS", "")


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        host = (self.headers.get("Host") or "").split(":")[0]
        if TRUSTED and host != "localhost" and not re.fullmatch(TRUSTED, host):
            return self.json(400, {"error": "untrusted host", "status": 400})
        path, _, query = self.path.partition("?")
        if path == "/health":
            return self.json(200, {"status": "ok", "backend": "control"})
        if path == "/api/ping":
            return self.json(200, {"pong": True})
        if PROBES and path == "/_oliva/slow":
            ms = 1000
            m = re.search(r"(?:^|&)ms=(\d+)", query)
            if m:
                ms = min(20000, int(m.group(1)))
            time.sleep(ms / 1000)
            return self.json(200, {"slept_ms": ms})
        if path.startswith("/api"):
            return self.json(404, {"error": "not found", "status": 404})
        return self.json(404, {"error": "not found", "status": 404})

    def json(self, code, body):
        data = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)


class Server(http.server.ThreadingHTTPServer):
    daemon_threads = False      # a request in flight is finished, not killed, when the process exits
    block_on_close = True


def main():
    server = Server(("", 80), Handler)
    signal.signal(signal.SIGTERM, lambda *a: threading.Thread(target=server.shutdown).start())
    print("control backend listening on :80", flush=True)
    server.serve_forever()
    server.server_close()
    print("control backend stopped", flush=True)


if __name__ == "__main__":
    main()
