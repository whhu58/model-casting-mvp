"""Serve versioned comp cards. Run behind HTTPS for use outside localhost."""
import base64
import binascii
import hmac
import json
import os
import re
import secrets
import sqlite3
from html import escape
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit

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

    def do_POST(self):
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
        with sqlite3.connect(DATABASE) as db:
            row = db.execute("select html from cards where id=?", (self.card_key(),)).fetchone()
        self.send(200, row[0], "text/html; charset=utf-8") if row else self.send(404)

    def do_DELETE(self):
        if not self.authorized():
            return self.send(401)
        with sqlite3.connect(DATABASE) as db:
            deleted = db.execute("delete from cards where id=?", (self.card_key(),)).rowcount
        self.send(204 if deleted else 404)


if __name__ == "__main__":
    if not os.environ.get("CARD_TOKEN"):
        raise SystemExit("Set CARD_TOKEN before starting the publisher.")
    with sqlite3.connect(DATABASE) as db:
        db.execute("create table if not exists cards (id text primary key, html blob not null)")
    ThreadingHTTPServer((os.getenv("CARD_HOST", "127.0.0.1"), int(os.getenv("PORT", "8000"))), Handler).serve_forever()
