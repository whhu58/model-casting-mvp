import base64
import json
import os
import sqlite3
import tempfile
import threading
import unittest
from http.client import HTTPConnection
from pathlib import Path
from unittest.mock import patch

import server


class SharingTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.enterContext(patch.object(server, "DATABASE", str(Path(tmp.name) / "test.db")))
        self.enterContext(patch.dict(os.environ, CARD_TOKEN="test"))
        with sqlite3.connect(server.DATABASE) as db:
            db.execute("create table cards(id text primary key, html blob not null)")
        self.service = server.ThreadingHTTPServer(("127.0.0.1", 0), server.Handler)
        threading.Thread(target=self.service.serve_forever, daemon=True).start()
        self.addCleanup(self.service.server_close)
        self.addCleanup(self.service.shutdown)

    def request(self, method, path, data=None, authenticated=False):
        conn = HTTPConnection(*self.service.server_address)
        try:
            headers = {"Authorization": "Bearer test"} if authenticated else {}
            conn.request(method, path, json.dumps(data) if data else None, headers)
            response = conn.getresponse()
            return response.status, response.read()
        finally:
            conn.close()

    def test_share_and_revoke(self):
        card = dict(name="A&B", city="NY", title="Beauty", size="", email="agent@example.com",
                    date="2026", photos=[dict(project="Campaign", credit="Lead", jpeg=base64.b64encode(b"\xff\xd8\xff").decode())],
                    private_notes="HIDDEN")
        self.assertEqual(self.request("POST", "/cards", card)[0], 401)
        status, body = self.request("POST", "/cards", card, True)
        self.assertEqual(status, 201)
        path = "/cards/" + json.loads(body)["id"]
        status, html = self.request("GET", path)
        self.assertEqual(status, 200)
        self.assertIn(b"A&amp;B", html)
        self.assertNotIn(b"HIDDEN", html)
        self.assertEqual(self.request("DELETE", path)[0], 401)
        self.assertEqual(self.request("DELETE", path, authenticated=True)[0], 204)
        self.assertEqual(self.request("GET", path)[0], 404)
        card["photos"] = []
        self.assertEqual(self.request("POST", "/cards", card, True)[0], 400)


if __name__ == "__main__":
    unittest.main()
