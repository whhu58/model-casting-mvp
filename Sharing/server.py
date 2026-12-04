"""Serve versioned comp cards. Run behind HTTPS for use outside localhost."""
import base64
import binascii
import hmac
import hashlib
import math
import json
import os
import re
import secrets
import sqlite3
from html import escape
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlsplit

DATABASE = os.environ.get("CARD_DB", "cards.sqlite3")
LIMIT = 24 * 1024 * 1024


def page(card):
    def field(obj, key):
        value = obj[key]
        if not isinstance(value, str) or len(value) > 4000:
            raise ValueError(key)
        return escape(value, quote=True)

    photos = card["photos"]
    if not isinstance(photos, list) or not 1 <= len(photos) <= 200:
        raise ValueError("photos")
    name, title, city, size, email, date = (
        field(card, k) for k in ("name", "title", "city", "size", "email", "date")
    )
    figures = []
    for photo in photos:
        encoded = photo["jpeg"]
        if not isinstance(encoded, str) or not base64.b64decode(encoded, validate=True).startswith(b"\xff\xd8\xff"):
            raise ValueError("jpeg")
        source = photo.get("source") or ""
        target = urlsplit(source)
        link = ""
        if target.scheme in ("http", "https") and target.hostname:
            link = f'<a href="{escape(source, quote=True)}" rel="noreferrer">作品出处</a>'
        figures.append(
            f'<figure><img alt="{field(photo, "project")}" src="data:image/jpeg;base64,{encoded}">'
            f'<details><summary>{field(photo, "project")}</summary><p>{field(photo, "credit")}</p>{link}</details></figure>'
        )
    mode = "projects" if card.get("layout") == "项目精选卡" else "classic"
    return f"""<!doctype html><html lang="zh-CN"><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1"><title>{name} · {title}</title>
<style>*{{box-sizing:border-box}}body{{margin:0 auto;padding:clamp(18px,4vw,60px);max-width:980px;background:#faf8f5;color:#222;font:16px/1.55 system-ui}}h1{{font:clamp(40px,8vw,80px)/1.1 Georgia,serif;margin:12px 0}}main{{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:18px}}figure{{margin:0}}img{{width:100%;height:auto;display:block}}figure:first-child,.projects figure{{grid-column:1/-1}}summary{{cursor:pointer;font-weight:600}}a{{color:#653529}}footer{{padding:2em 0}}</style>
<header><small>{title}</small><h1>{name}</h1><p>{city} {size}</p></header>
<main class="{mode}">{''.join(figures)}</main><footer><a href="mailto:{email}">{email}</a><p>{date}</p></footer></html>""".encode()


def feed_post(post):
    fields = {"id": 36, "author": 100, "message": 1000, "city": 100, "amount": 40,
              "kind": 12, "currency": 3, "rateUnit": 8}
    clean = {key: post[key] for key in fields}
    if any(not isinstance(clean[key], str) or len(clean[key]) > limit for key, limit in fields.items()):
        raise ValueError("Invalid text")
    if not re.fullmatch(r"[0-9a-fA-F-]{36}", clean["id"]) or not clean["author"].strip():
        raise ValueError("Invalid post")
    kinds = ("职业动态", "城市档期", "寻找拍摄")
    if clean["kind"] not in kinds:
        raise ValueError("Invalid kind")
    categories = post["categories"]
    if not isinstance(categories, list) or len(categories) > 7 or any(
        category not in ("品牌广告", "杂志 / Editorial", "Lookbook", "电商", "Digitals", "秀场", "创意 / Test")
        for category in categories
    ):
        raise ValueError("Invalid categories")
    clean["categories"] = categories
    for key in ("createdAt", "availableFrom", "availableUntil"):
        value = post.get(key)
        if value is None and key != "createdAt":
            continue
        if type(value) not in (int, float) or not math.isfinite(value) or abs(value) > 10**11:
            raise ValueError("Invalid date")
        clean[key] = value
    if clean["currency"] not in ("USD", "CNY", "EUR") or clean["rateUnit"] not in ("小时", "半天", "天", "项目"):
        raise ValueError("Invalid rate unit")
    kind = clean["kind"]
    if kind == kinds[0] and not clean["message"].strip() or kind != kinds[0] and not clean["city"].strip():
        raise ValueError("Missing content")
    if kind == kinds[2] and not categories:
        raise ValueError("Missing categories")
    if clean["amount"] and (not re.fullmatch(r"[0-9]+(?:[.][0-9]{1,2})?", clean["amount"]) or float(clean["amount"]) <= 0):
        raise ValueError("Invalid amount")
    if clean.get("availableFrom", -math.inf) > clean.get("availableUntil", math.inf):
        raise ValueError("Invalid date range")
    return clean


def public_profile(raw, name):
    profile = {"name": name, "city": "", "bio": "", "cardURL": ""}
    if not isinstance(raw, dict):
        return profile
    for key, limit in (("city", 100), ("bio", 500), ("cardURL", 1000)):
        value = raw.get(key)
        if isinstance(value, str) and len(value) <= limit:
            profile[key] = value
    link = urlsplit(profile["cardURL"])
    if link.scheme not in ("https", "http") or not link.hostname or link.username or link.password:
        profile["cardURL"] = ""
    return profile


class Handler(BaseHTTPRequestHandler):
    def send(self, status, payload=b"", mime="text/plain; charset=utf-8"):
        self.send_response(status)
        self.send_header("Content-Type", mime)
        self.send_header("Content-Length", str(len(payload)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Referrer-Policy", "no-referrer")
        self.send_header("Content-Security-Policy", "default-src 'none'; img-src data:; style-src 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'")
        self.end_headers()
        self.wfile.write(payload)

    def authorized(self):
        expected = "Bearer " + os.environ["CARD_TOKEN"]
        return hmac.compare_digest(self.headers.get("Authorization", "").encode(), expected.encode())

    def feed_owner(self):
        key = self.headers.get("Authorization", "").removeprefix("Bearer ")
        if not re.fullmatch(r"[0-9a-f]{64}", key):
            return None
        return hashlib.sha256(key.encode()).hexdigest()

    def social_json(self, value):
        return self.send(200, json.dumps(value).encode(), "application/json")

    def get_social(self, path, query):
        owner = self.feed_owner()
        if not owner:
            return self.send(401)
        view = parse_qs(query).get("view", [""])[0]
        with sqlite3.connect(DATABASE) as db:
            if path == "/social" and view == "notifications":
                rows = db.execute(
                    "select reply.seq, reply.post_id, reply.author_name, reply.message from replies reply "
                    "join feed on feed.post_id=reply.post_id "
                    "left join replies parent on parent.seq=reply.parent "
                    "where (feed.owner=? or parent.owner=?) and reply.owner<>? order by reply.seq desc limit 100",
                    (owner, owner, owner)
                ).fetchall()
                return self.social_json([dict(id=i, postID=p, author=a, message=m) for i,p,a,m in rows])
            if path == "/social" and view in ("saved", "following"):
                link = ("join saved on saved.post_id=feed.post_id and saved.owner=?" if view == "saved" else
                        "join follows on follows.author=feed.owner and follows.owner=?")
                rows = db.execute(
                    "select feed.owner, feed.body from feed " + link + " order by feed.seq desc limit 100", (owner,)
                ).fetchall()
                return self.social_json([{"post": json.loads(body), "owned": owner == author} for author, body in rows])
            post = db.execute("select owner, body from feed where post_id=?", (path.removeprefix("/social/"),)).fetchone()
            if not post:
                return self.send(404)
            post_id = path.removeprefix("/social/")
            author, body = post
            profile = db.execute("select body from profiles where owner=?", (author,)).fetchone()
            replies = db.execute(
                "select seq, author_name, message, parent from replies where post_id=? order by seq desc limit 100", (post_id,)
            ).fetchall()
            saved = db.execute("select 1 from saved where owner=? and post_id=?", (owner, post_id)).fetchone()
            following = db.execute("select 1 from follows where owner=? and author=?", (owner, author)).fetchone()
            return self.social_json({
                "profile": json.loads(profile[0]) if profile else public_profile(None, json.loads(body)["author"]),
                "own": owner == author, "saved": bool(saved), "following": bool(following),
                "replies": [dict(id=i, author=a, message=m, parent=p) for i,a,m,p in reversed(replies)]
            })

    def write_social(self, post_id):
        owner = self.feed_owner()
        if not owner:
            return self.send(401)
        try:
            size = int(self.headers.get("Content-Length", "0"))
            if not 0 < size <= 8192:
                return self.send(413)
            data = json.loads(self.rfile.read(size))
            action = data["action"]
            enabled = data.get("enabled")
        except (KeyError, TypeError, ValueError, AttributeError):
            return self.send(400)
        with sqlite3.connect(DATABASE) as db:
            # Serialize target lookup and mutation with post deletion.
            db.execute("begin immediate")
            existing = db.execute("select owner from feed where post_id=?", (post_id,)).fetchone()
            if not existing:
                return self.send(404)
            author = existing[0]
            if action in ("save", "follow") and isinstance(enabled, bool):
                if action == "save":
                    sql = "insert or ignore into saved values (?,?)" if enabled else "delete from saved where owner=? and post_id=?"
                    db.execute(sql, (owner, post_id))
                elif owner != author:
                    sql = "insert or ignore into follows values (?,?)" if enabled else "delete from follows where owner=? and author=?"
                    db.execute(sql, (owner, author))
                else:
                    return self.send(400)
            elif action == "reply":
                name, message, parent = data.get("author"), data.get("message"), data.get("parent")
                if not isinstance(name, str) or not 1 <= len(name.strip()) <= 100:
                    return self.send(400)
                if not isinstance(message, str) or not 1 <= len(message.strip()) <= 1000:
                    return self.send(400)
                if parent is not None and (type(parent) is not int or not 0 < parent < 2**63 or not db.execute(
                    "select 1 from replies where seq=? and post_id=?", (parent, post_id)
                ).fetchone()):
                    return self.send(400)
                db.execute("insert into replies(post_id, owner, author_name, message, parent) values (?,?,?,?,?)",
                           (post_id, owner, name.strip(), message.strip(), parent))
            else:
                return self.send(400)
        return self.send(204)

    def get_feed(self, query):
        try:
            cursor = int(parse_qs(query).get("before", [str(2**63 - 1)])[0])
            if not 0 < cursor < 2**63:
                return self.send(400)
        except ValueError:
            return self.send(400)
        owner = self.feed_owner()
        with sqlite3.connect(DATABASE) as db:
            rows = db.execute(
                "select seq, owner, body from feed where seq < ? order by seq desc limit 21", (cursor,)
            ).fetchall()
        response = {"posts": [{"post": json.loads(body), "owned": owner == author} for _, author, body in rows[:20]],
                    "next": rows[19][0] if len(rows) > 20 else None}
        self.send(200, json.dumps(response).encode(), "application/json")

    def write_feed(self):
        owner = self.feed_owner()
        if not owner:
            return self.send(401)
        try:
            size = int(self.headers.get("Content-Length", "0"))
            if not 0 < size <= 8192:
                return self.send(413)
            raw = json.loads(self.rfile.read(size))
            post = feed_post(raw)
            profile = public_profile(raw.get("profile"), post["author"])
        except (ValueError, KeyError, TypeError, OverflowError):
            return self.send(400)
        with sqlite3.connect(DATABASE) as db:
            changed = db.execute(
                "insert into feed(post_id, owner, body) values(?,?,?) "
                "on conflict(post_id) do update set body=excluded.body where owner=excluded.owner",
                (post["id"], owner, json.dumps(post))
            ).rowcount
            if changed and isinstance(raw.get("profile"), dict):
                if "cardURL" not in raw["profile"]:
                    previous = db.execute("select body from profiles where owner=?", (owner,)).fetchone()
                    if previous:
                        profile["cardURL"] = json.loads(previous[0])["cardURL"]
                db.execute("insert into profiles values (?,?) on conflict(owner) do update set body=excluded.body",
                           (owner, json.dumps(profile)))
        self.send(204 if changed else 403)

    def do_POST(self):
        match = re.fullmatch(r"/social/([0-9a-fA-F-]{36})", self.path)
        if match:
            return self.write_social(match[1]) if os.getenv("ENABLE_FEED") == "1" else self.send(404)
        if self.path == "/feed":
            return self.write_feed() if os.getenv("ENABLE_FEED") == "1" else self.send(404)
        if self.path != "/cards":
            return self.send(404)
        if not self.authorized():
            return self.send(401)
        try:
            count = int(self.headers.get("Content-Length", "0"))
            if not 0 < count <= LIMIT:
                return self.send(413)
            html = page(json.loads(self.rfile.read(count)))
        except (ValueError, KeyError, TypeError, AttributeError, binascii.Error):
            return self.send(400)
        key = secrets.token_urlsafe(24)
        with sqlite3.connect(DATABASE) as db:
            db.execute("insert into cards values (?,?)", (key, html))
        self.send(201, json.dumps({"id": key}).encode(), "application/json")

    def card_key(self):
        match = re.fullmatch(r"/cards/([a-zA-Z0-9_-]{32})", self.path)
        return match.group(1) if match else ""

    def do_GET(self):
        parts = urlsplit(self.path)
        if parts.path == "/social" or re.fullmatch(r"/social/[0-9a-fA-F-]{36}", parts.path):
            return self.get_social(parts.path, parts.query) if os.getenv("ENABLE_FEED") == "1" else self.send(404)
        if parts.path == "/feed":
            return self.get_feed(parts.query) if os.getenv("ENABLE_FEED") == "1" else self.send(404)
        with sqlite3.connect(DATABASE) as db:
            row = db.execute("select html from cards where id=?", (self.card_key(),)).fetchone()
        self.send(200, row[0], "text/html; charset=utf-8") if row else self.send(404)

    def do_DELETE(self):
        match = re.fullmatch(r"/feed/([0-9a-fA-F-]{36})", self.path)
        if match:
            if os.getenv("ENABLE_FEED") != "1":
                return self.send(404)
            owner = self.feed_owner()
            if not owner:
                return self.send(401)
            with sqlite3.connect(DATABASE) as db:
                deleted = db.execute("delete from feed where post_id=? and owner=?", (match[1], owner)).rowcount
                if deleted:
                    db.execute("delete from replies where post_id=?", (match[1],))
                    db.execute("delete from saved where post_id=?", (match[1],))
            return self.send(204)
        if not self.authorized():
            return self.send(401)
        with sqlite3.connect(DATABASE) as db:
            deleted = db.execute("delete from cards where id=?", (self.card_key(),)).rowcount
        self.send(204 if deleted else 404)


def initialize():
    with sqlite3.connect(DATABASE) as db:
        db.execute("create table if not exists cards (id text primary key, html blob not null)")
        db.execute("create table if not exists feed (seq integer primary key autoincrement, "
                   "post_id text unique not null, owner text not null, body text not null)")
        db.execute("create table if not exists profiles(owner text primary key, body text not null)")
        db.execute("create table if not exists saved(owner text, post_id text, primary key(owner, post_id))")
        db.execute("create table if not exists follows(owner text, author text, primary key(owner, author))")
        db.execute("create table if not exists replies(seq integer primary key autoincrement, post_id text, "
                   "owner text, author_name text, message text, parent integer)")
        db.execute("create index if not exists replies_post on replies(post_id, seq)")


if __name__ == "__main__":
    if not os.environ.get("CARD_TOKEN"):
        raise SystemExit("Set CARD_TOKEN before starting the publisher.")
    initialize()
    ThreadingHTTPServer((os.getenv("CARD_HOST", "127.0.0.1"), int(os.getenv("PORT", "8000"))), Handler).serve_forever()
