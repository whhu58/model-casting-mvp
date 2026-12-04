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


    def test_social_actions_between_devices(self):
        writer, reader, outsider = "a" * 64, "b" * 64, "c" * 64
        post = dict(id=str(uuid.uuid4()), author="Mina", message="Open on Thursday", city="Boston", amount="",
                    kind="城市档期", currency="USD", rateUnit="天", categories=[], createdAt=790000001,
                    profile=dict(city="Boston", bio="Editorial model", cardURL="https://example.com/cards/sample",
                                 birthday="private"))
        path = "/social/" + post["id"]

        def get(url, who):
            status, body = self.request("GET", url, owner=who)
            self.assertEqual(status, 200)
            return json.loads(body)

        with patch.dict(os.environ, ENABLE_FEED="1"):
            self.assertEqual(self.request("POST", "/feed", post, owner=writer)[0], 204)
            self.assertEqual(self.request("GET", path)[0], 401)
            profile = get(path, reader)["profile"]
            self.assertEqual(profile["cardURL"], "https://example.com/cards/sample")
            self.assertNotIn("birthday", profile)
            del post["profile"]["cardURL"]
            self.assertEqual(self.request("POST", "/feed", post, owner=writer)[0], 204)
            self.assertEqual(get(path, reader)["profile"]["cardURL"], profile["cardURL"])
            for action in ("save", "follow"):
                self.assertEqual(self.request("POST", path, dict(action=action, enabled=True), owner=reader)[0], 204)
            self.assertTrue(get(path, reader)["saved"])
            self.assertTrue(get(path, reader)["following"])
            self.assertFalse(get(path, outsider)["saved"])
            self.assertEqual(get("/social?view=saved", outsider), [])
            self.assertEqual(get("/social?view=saved", reader)[0]["post"]["id"], post["id"])
            self.assertEqual(get("/social?view=following", reader)[0]["post"]["id"], post["id"])
            reply = dict(action="reply", author="Alex", message="Can you do 10 am?")
            self.assertEqual(self.request("POST", path, reply, owner=reader)[0], 204)
            parent = get("/social?view=notifications", writer)[0]["id"]
            self.assertEqual(get("/social?view=notifications", outsider), [])
            self.assertEqual(self.request("POST", path, dict(action="reply", author="Mina", message="Yes", parent=parent),
                                          owner=writer)[0], 204)
            self.assertEqual(get("/social?view=notifications", reader)[0]["message"], "Yes")
            self.assertEqual(get(path, reader)["replies"][-1]["parent"], parent)
            self.request("DELETE", "/feed/" + post["id"], owner=writer)
            self.assertEqual(get("/social?view=saved", reader), [])
            self.assertEqual(get("/social?view=notifications", reader), [])


    def test_extended_social_lifecycle(self):
        a,b,c = "a"*64,"b"*64,"c"*64
        post = dict(id=str(uuid.uuid4()).upper(), author="Model A", message="Available", city="", amount="",
                    kind="职业动态", currency="USD", rateUnit="天", categories=[], createdAt=790000000,
                    profile=dict(avatar=base64.b64encode(b"\xff\xd8\xff").decode()))
        route = "/social/" + post["id"]
        def data(url, who):
            status, body = self.request("GET", url, owner=who)
            self.assertEqual(status, 200)
            return json.loads(body)
        def action(url, who, kind, **fields):
            return self.request("POST", url, dict(action=kind, **fields), owner=who)[0]

        with patch.dict(os.environ, ENABLE_FEED="1"):
            self.assertEqual(self.request("POST", "/feed", post, owner=a)[0], 204)
            self.assertEqual(data("/feed", b)["posts"][0]["avatar"], post["profile"]["avatar"])
            self.assertEqual(action(route, b, "react", reaction="support"), 204)
            self.assertEqual(data("/feed", a)["posts"][0]["reactions"], {"support": 1})
            self.assertEqual(action(route, b, "react", reaction="celebrate"), 204)
            self.assertEqual(data("/feed", a)["posts"][0]["reactions"], {"celebrate": 1})
            self.assertEqual(action(route, b, "connect", author="Model B"), 204)
            peer = data("/social?view=people", a)[0]
            self.assertEqual(peer["state"], "incoming")
            self.assertEqual(action("/social", c, "accept", peer=peer["id"]), 404)
            b_peer = data("/social?view=people", b)[0]["id"]
            self.assertEqual(action(route, b, "send", peer=b_peer, message="See this"), 403)
            self.assertEqual(action("/social", a, "accept", peer=peer["id"]), 204)
            self.assertEqual(action(route, b, "send", peer=b_peer, message="See this"), 204)
            self.assertEqual(data("/social?view=inbox", a)[0]["message"], "See this")
            self.assertEqual(data("/social?view=inbox", c), [])
            self.assertEqual(action(route, b, "repost", author="Model B", message="Worth seeing"), 204)
            self.assertEqual(data("/feed", a)["posts"][0]["original"]["id"], post["id"])
            self.assertEqual(action(route, c, "report", message="垃圾内容"), 204)
            self.assertEqual(len(data("/feed", c)["posts"]), 1)
            self.assertEqual(len(data("/feed", a)["posts"]), 2)
            self.assertEqual(action(route, c, "unhide"), 204)
            self.assertEqual(action(route, c, "mute"), 204)
            self.assertEqual(len(data("/feed", c)["posts"]), 1)
            author_id = data("/social?view=muted", c)[0]["id"]
            self.assertEqual(action("/social", c, "unmute", peer=author_id), 204)
            self.assertEqual(len(data("/feed", c)["posts"]), 2)


    def test_photo_posts_round_trip(self):
        device = "c" * 64
        photo = base64.b64encode(b"\xff\xd8\xff").decode()
        post = dict(id=str(uuid.uuid4()).upper(), author="Model", message="", city="", amount="",
                    kind="职业动态", currency="USD", rateUnit="天", categories=[], createdAt=790000000, photos=[photo])
        with patch.dict(os.environ, ENABLE_FEED="1"):
            self.assertEqual(self.request("POST", "/feed", post, owner=device)[0], 204)
            _, body = self.request("GET", "/feed")
            self.assertEqual(json.loads(body)["posts"][0]["post"]["photos"], [photo])
            post["photos"] = [photo] * 4
            self.assertEqual(self.request("POST", "/feed", post, owner=device)[0], 400)
            post["photos"] = ["aGVsbG8="]
            self.assertEqual(self.request("POST", "/feed", post, owner=device)[0], 400)


if __name__ == "__main__":
    unittest.main()
