# A minimal backend for the image gate's tests (tests/image-gate.sh). Behaviour by environment:
#   HEALTH=ok|missing|db|html   TERM_MODE=handle|ignore   SLOW=yes (serves /_oliva/slow)
import http.server, os, signal, socket, sys, time

MODE = os.environ.get("HEALTH", "ok")
SLOW = os.environ.get("SLOW", "no") == "yes"


class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        if SLOW and self.path.startswith("/_oliva/slow"):
            return self.reply(200, "application/json", b'{"slept_ms":1}')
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


signal.signal(signal.SIGTERM, (lambda *a: sys.exit(0)) if os.environ.get("TERM_MODE", "handle") == "handle" else signal.SIG_IGN)
http.server.ThreadingHTTPServer(("", 80), H).serve_forever()
