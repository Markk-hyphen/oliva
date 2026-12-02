"""oliva-test for the control backend: the server's handlers, without a database."""
import io
import json
import unittest
from unittest import mock

import server


class FakeRequest(server.Handler):
    def __init__(self, path, host="localhost"):
        self.path = path
        self.headers = {"Host": host}
        self.wfile = io.BytesIO()
        self.sent = {}

    def send_response(self, code, message=None):
        self.code = code

    def send_header(self, key, value):
        self.sent[key] = value

    def end_headers(self):
        pass

    def body(self):
        return json.loads(self.wfile.getvalue())


class HandlerTest(unittest.TestCase):
    def test_health_is_json_and_ok(self):
        r = FakeRequest("/health"); r.do_GET()
        self.assertEqual((r.code, r.sent["Content-Type"], r.body()["status"]), (200, "application/json", "ok"))

    def test_api_errors_use_the_envelope(self):
        r = FakeRequest("/api/nope"); r.do_GET()
        self.assertEqual((r.code, r.body()), (404, {"error": "not found", "status": 404}))

    def test_trusted_hosts_refuse_another_host_but_keep_localhost(self):
        with mock.patch.object(server, "TRUSTED", r"example\.org"):
            r = FakeRequest("/health", host="evil.test"); r.do_GET(); self.assertEqual(r.code, 400)
            r = FakeRequest("/health", host="localhost"); r.do_GET(); self.assertEqual(r.code, 200)


if __name__ == "__main__":
    unittest.main()
