#!/usr/bin/env python3
# SPDX-License-Identifier: MIT - Copyright (c) 2024 Vladimir Krinitsyn (DBinvent.com)
"""[e2e] A stand-in for Cloudflare's API, Claude's Messages API and Telegram's Bot API: nothing leaves the test.

  cf_stub.py <port> <accounts.json> <calls.jsonl>

accounts.json, read at every call (the test edits it between steps):
  {"<account id>": {"token": "<API token>", "type": "standard", "zones": [{"name": "myapp.dev", "plan": "free"}]}}

Cloudflare (under /client/v4), the account's token as Bearer, else 403 with Cloudflare's 10000:
  GET  /accounts/<id>                      its type
  GET  /zones?account.id=<id>&page=<n>     its zones, 50 a page
  POST /accounts/<id>/email/sending/send   a mail, answered delivered
Claude, the key CLAUDE_KEY of the environment as x-api-key, else 401:
  POST /v1/messages                        a website read and judged, by the name of its host: `parked.` no, `unsure.`
                                           not read, any other yes
Telegram:
  POST /bot<token>/sendMessage             a message, answered ok

Every call - its method, path, the JSON body and whether its key was right - goes to calls.jsonl, one line each.
The keys - the Authorization header, x-api-key, the bot token - are never written there: only whether they matched.
"""
import json
import os
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

PORT, ACCOUNTS, CALLS = int(sys.argv[1]), sys.argv[2], sys.argv[3]
CLAUDE_KEY = os.environ.get("CLAUDE_KEY", "")
BOTS = "bots"  # accounts.json may name the bot tokens Telegram takes: {"bots": ["<token>", ...]}


def accounts() -> dict:
    with open(ACCOUNTS) as f:
        return json.load(f)


class Stub(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def answer(self, status: int, body: dict) -> None:
        b = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("content-type", "application/json")
        self.send_header("content-length", str(len(b)))
        self.end_headers()
        self.wfile.write(b)

    def note(self, path: str, body, keyed: bool) -> None:
        with open(CALLS, "a") as f:
            f.write(json.dumps({"method": self.command, "path": path, "body": body, "keyed": keyed}) + "\n")

    def cf(self, account: str):
        a = accounts().get(account)
        keyed = a is not None and self.headers.get("authorization", "") == f"Bearer {a.get('token')}"
        return a, keyed

    def refused(self) -> None:
        self.answer(403, {"success": False, "errors": [{"code": 10000, "message": "Authentication error"}]})

    def judged(self, asked: str) -> dict:
        says = json.dumps({"answer": "no", "why": "A parked domain, no project there."} if "//parked." in asked
                          else {"answer": "yes", "why": "A page of the test's."})
        page = {"type": "web_fetch_result", "url": "https://the.site", "content": {
            "type": "document", "source": {"type": "text", "media_type": "text/plain", "data": "a page"}}}
        if "//unsure." in asked:
            page = {"type": "web_fetch_tool_result_error", "error_code": "url_not_accessible"}
        return {"id": "msg_test", "type": "message", "role": "assistant", "model": "stand-in", "stop_reason": "end_turn", "content": [
            {"type": "server_tool_use", "id": "srvtoolu_1", "name": "web_fetch", "input": {"url": "https://the.site"}},
            {"type": "web_fetch_tool_result", "tool_use_id": "srvtoolu_1",
             "content": page},
            {"type": "text", "text": says}], "usage": {"input_tokens": 1, "output_tokens": 1}}

    def do_GET(self):
        u = urlparse(self.path)
        p = u.path.removeprefix("/client/v4")
        q = parse_qs(u.query)
        if p.startswith("/accounts/") and p.count("/") == 2:
            a, keyed = self.cf(p.split("/")[2])
            self.note(u.path, None, keyed)
            if not keyed:
                return self.refused()
            return self.answer(200, {"success": True, "result": {"id": p.split("/")[2], "type": a.get("type", "standard")}})
        if p == "/zones":
            a, keyed = self.cf(q.get("account.id", [""])[0])
            self.note(u.path, None, keyed)
            if not keyed:
                return self.refused()
            page = int(q.get("page", ["1"])[0])
            zones = a.get("zones", [])
            pages = max(1, (len(zones) + 49) // 50)
            part = zones[(page - 1) * 50:page * 50]
            return self.answer(200, {"success": True, "result": [{"name": z["name"], "plan": {"legacy_id": z["plan"]}} for z in part],
                                     "result_info": {"page": page, "total_pages": pages}})
        self.answer(404, {"success": False})

    def do_POST(self):
        u = urlparse(self.path)
        n = int(self.headers.get("content-length", "0") or 0)
        raw = self.rfile.read(n) if n else b""
        try:
            body = json.loads(raw) if raw else None
        except ValueError:
            body = {"form": raw.decode(errors="replace")}
        p = u.path.removeprefix("/client/v4")
        if p.startswith("/accounts/") and p.endswith("/email/sending/send"):
            a, keyed = self.cf(p.split("/")[2])
            self.note(u.path, body, keyed)
            if not keyed:
                return self.refused()
            return self.answer(200, {"success": True, "result": {"delivered": [body.get("to")] if body else [], "queued": [], "permanent_bounces": []}})
        if p == "/v1/messages":
            keyed = bool(CLAUDE_KEY) and self.headers.get("x-api-key", "") == CLAUDE_KEY
            self.note(p, body, keyed)
            if not keyed:
                return self.answer(401, {"type": "error", "error": {"type": "authentication_error", "message": "invalid x-api-key"}})
            return self.answer(200, self.judged(json.dumps((body or {}).get("messages", []))))
        if p.startswith("/bot") and p.endswith("/sendMessage"):
            token = p[len("/bot"):-len("/sendMessage")]
            keyed = token in accounts().get(BOTS, [])
            self.note("/bot<token>/sendMessage", body, keyed)
            if not keyed:
                return self.answer(401, {"ok": False, "error_code": 401, "description": "Unauthorized"})
            return self.answer(200, {"ok": True, "result": {"message_id": 1}})
        self.answer(404, {"success": False})


if __name__ == "__main__":
    ThreadingHTTPServer(("0.0.0.0", PORT), Stub).serve_forever()
