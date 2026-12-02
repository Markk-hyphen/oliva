# A minimal backend for the image gate's tests (tests/image-gate.sh). Behaviour by environment:
#   HEALTH=ok|missing|db|html   TERM_MODE=handle|drop|ignore   SLOW=yes (serves /_oliva/slow?ms=N)
import http.server, os, signal, socket, sys, threading, time

MODE = os.environ.get("HEALTH", "ok")
SLOW = os.environ.get("SLOW", "no") == "yes"


class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        if SLOW and self.path.startswith("/_oliva/slow"):
            ms = 1
            if "ms=" in self.path:
                ms = min(20000, int(self.path.split("ms=")[1].split("&")[0] or 1))
            time.sleep(ms / 1000)
            return self.reply(200, "application/json", b'{"slept_ms":%d}' % ms)
        if self.path != "/health" or MODE == "missing":
            return self.reply(404, "text/plain", b"not found")
        if MODE == "db":   # needs a database: there is none in the gate
            try:
                socket.create_connection(("database", 5432), timeout=2).close()
            except OSError:
                return self.reply(500, "text/plain", b"no database")
        if MODE == "html":
            return self.reply(200, "text/html", b"<p>ok</p>")
        return self.reply(200, "application/json", b'{"status":"ok"}')

    def reply(self, code, ct, body):
        self.send_response(code)
        self.send_header("Content-Type", ct)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *a):
        pass


class Server(http.server.ThreadingHTTPServer):
    # Not the stdlib default (daemon threads): a request in flight must be finished, not killed,
    # when the process exits. server_close() joins the request threads.
    daemon_threads = False
    block_on_close = True


server = Server(("", 80), H)
# handle: stop accepting, finish what is in flight, then exit; drop: exit at once, cutting
# requests in flight; ignore: SIGTERM ignored.
TERM_MODE = os.environ.get("TERM_MODE", "handle")
if TERM_MODE == "handle":
    signal.signal(signal.SIGTERM, lambda *a: threading.Thread(target=server.shutdown).start())
elif TERM_MODE == "drop":
    signal.signal(signal.SIGTERM, lambda *a: os._exit(0))
else:
    signal.signal(signal.SIGTERM, signal.SIG_IGN)
server.serve_forever()
server.server_close()
