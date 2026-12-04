import base64
import json
import os
import tempfile
import threading
import unittest
import uuid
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
        server.initialize()
        self.service = server.ThreadingHTTPServer(("127.0.0.1", 0), server.Handler)
        threading.Thread(target=self.service.serve_forever, daemon=True).start()
        self.addCleanup(self.service.server_close)
        self.addCleanup(self.service.shutdown)

    def request(self, method, path, data=None, authenticated=False, owner=None):
        conn = HTTPConnection(*self.service.server_address)
        try:
            headers = {"Authorization": "Bearer test"} if authenticated else {}
            if owner:
                headers["Authorization"] = "Bearer " + owner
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


    def test_community_posts_are_visible_and_owner_can_edit(self):
        owner, reader = "a" * 64, "b" * 64
        post = dict(id=str(uuid.uuid4()), author="Model A", message="Available", city="Boston", amount="1200",
                    kind="寻找拍摄", currency="USD", rateUnit="天", categories=["品牌广告"], createdAt=790000000,
                    birthday="private")
        with patch.dict(os.environ, ENABLE_FEED="1"):
            self.assertEqual(self.request("POST", "/feed", post)[0], 401)
            self.assertEqual(self.request("POST", "/feed", post, owner=owner)[0], 204)
            fetched = json.loads(self.request("GET", "/feed", owner=reader)[1])["posts"][0]
            self.assertFalse(fetched["owned"])
            self.assertEqual(fetched["post"]["author"], "Model A")
            self.assertNotIn("birthday", fetched["post"])
            post["message"] = "Updated dates"
            self.assertEqual(self.request("POST", "/feed", post, owner=reader)[0], 403)
            self.assertEqual(self.request("POST", "/feed", post, owner=owner)[0], 204)
            fetched = json.loads(self.request("GET", "/feed", owner=owner)[1])["posts"][0]
            self.assertTrue(fetched["owned"])
            self.assertEqual(fetched["post"]["message"], "Updated dates")
            self.request("DELETE", "/feed/" + post["id"], owner=reader)
            self.assertEqual(len(json.loads(self.request("GET", "/feed")[1])["posts"]), 1)
            self.request("DELETE", "/feed/" + post["id"], owner=owner)
            self.assertEqual(json.loads(self.request("GET", "/feed")[1])["posts"], [])


if __name__ == "__main__":
    unittest.main()
