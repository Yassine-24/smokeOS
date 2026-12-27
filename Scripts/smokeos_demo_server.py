#!/usr/bin/env python3
"""Local demo driver for the smokeOS Berry script.

Serves JSON state that the script polls. Never talks to Slack and never stores
credentials. Demo sequences are mocked on purpose: the AWTRIX Linux simulator
has no microphone, speaker, or buttons.
"""

from __future__ import annotations

import argparse
import json
import threading
import time
import urllib.error
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any


DEMO_REPLY = "NEPTUNE."
LONG_REPLY = (
    "1. TACTILE MEDICAL DIGITAL FIRMWARE ENGINEER INTERN "
    "2. CROWDSTRIKE IT LAUNCH INTERN "
    "3. LIGHTMATTER ELECTRICAL ENGINEERING INTERN"
)
NOTICE = "SMOKE HAS AN UPDATE"


class DemoState:
    def __init__(self, awtrix: str) -> None:
        self.awtrix = awtrix.rstrip("/")
        self.lock = threading.Lock()
        self.state = "idle"
        self.text = ""
        self.unread = 0
        self.notice = ""
        self.seq = 0
        self.ask_id = 0

    def snapshot(self) -> dict[str, Any]:
        with self.lock:
            return {
                "state": self.state,
                "text": self.text,
                "unread": self.unread,
                "notice": self.notice,
                "seq": self.seq,
            }

    def set(self, **fields: Any) -> dict[str, Any]:
        with self.lock:
            if "state" in fields:
                self.state = str(fields["state"])
            if "text" in fields:
                self.text = str(fields["text"])
            if "unread" in fields:
                self.unread = max(0, int(fields["unread"]))
            if "notice" in fields:
                self.notice = str(fields["notice"])
            self.seq += 1
            snap = {
                "state": self.state,
                "text": self.text,
                "unread": self.unread,
                "notice": self.notice,
                "seq": self.seq,
            }
        if snap["unread"] > 0 and snap["notice"]:
            self.push_awtrix_notice(snap["notice"])
        return snap

    def bump(self) -> int:
        with self.lock:
            self.ask_id += 1
            return self.ask_id

    def current(self, token: int) -> bool:
        with self.lock:
            return token == self.ask_id

    def push_awtrix_notice(self, notice: str) -> None:
        payload = json.dumps({"text": notice, "wakeup": True}).encode("utf-8")
        req = urllib.request.Request(
            self.awtrix + "/api/v1/notifications",
            data=payload,
            headers={"Content-Type": "application/json"},
            method="POST",
        )
        try:
            urllib.request.urlopen(req, timeout=2).read()
        except (urllib.error.URLError, TimeoutError, ValueError):
            pass

    def show_smokeos(self) -> None:
        payload = json.dumps({"name": "smokeOS", "fast": True}).encode("utf-8")
        req = urllib.request.Request(
            self.awtrix + "/api/v1/apps/active",
            data=payload,
            headers={"Content-Type": "application/json"},
            method="PUT",
        )
        try:
            urllib.request.urlopen(req, timeout=2).read()
        except (urllib.error.URLError, TimeoutError, ValueError):
            pass

    def run_ask(self, reply: str) -> None:
        token = self.bump()
        self.show_smokeos()
        self.set(state="listening", text="", unread=0, notice="")
        time.sleep(1.6)
        if not self.current(token):
            return
        self.set(state="thinking", text="")
        time.sleep(1.8)
        if not self.current(token):
            return
        self.set(state="reply", text=reply)


STATE: DemoState | None = None


class Handler(BaseHTTPRequestHandler):
    def log_message(self, format: str, *args: Any) -> None:
        return

    def _send(self, code: int, payload: Any, content_type: str = "application/json") -> None:
        body = payload if isinstance(payload, (bytes, bytearray)) else json.dumps(payload).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def _read_json(self) -> dict[str, Any]:
        length = int(self.headers.get("Content-Length", "0") or "0")
        if length <= 0:
            return {}
        raw = self.rfile.read(length)
        if not raw:
            return {}
        data = json.loads(raw.decode("utf-8"))
        return data if isinstance(data, dict) else {}

    def do_GET(self) -> None:  # noqa: N802
        assert STATE is not None
        if self.path.split("?", 1)[0] == "/smokeos/state":
            self._send(200, STATE.snapshot())
            return
        if self.path.split("?", 1)[0] == "/smokeos/health":
            self._send(200, {"ok": True})
            return
        self._send(404, {"error": "not found"})

    def do_POST(self) -> None:  # noqa: N802
        assert STATE is not None
        path = self.path.split("?", 1)[0]
        try:
            body = self._read_json()
        except json.JSONDecodeError:
            self._send(400, {"error": "invalid json"})
            return

        if path == "/smokeos/state":
            self._send(200, STATE.set(**body))
            return
        if path == "/smokeos/event":
            event = str(body.get("event", ""))
            if event == "assistant":
                threading.Thread(target=STATE.run_ask, args=(DEMO_REPLY,), daemon=True).start()
            self._send(200, {"ok": True})
            return
        if path == "/smokeos/demo":
            name = str(body.get("name", "idle"))
            self._send(200, apply_demo(name, body))
            return
        self._send(404, {"error": "not found"})


def apply_demo(name: str, body: dict[str, Any]) -> dict[str, Any]:
    assert STATE is not None
    token = STATE.bump()
    STATE.show_smokeos()
    if name == "idle":
        return STATE.set(state="idle", text="", unread=0, notice="")
    if name == "listening":
        return STATE.set(state="listening", text="", unread=STATE.snapshot()["unread"], notice="")
    if name == "thinking":
        return STATE.set(state="thinking", text="")
    if name == "reply":
        text = str(body.get("text") or DEMO_REPLY)
        return STATE.set(state="reply", text=text, unread=0)
    if name == "long":
        return STATE.set(state="reply", text=LONG_REPLY, unread=0)
    if name == "error":
        text = str(body.get("text") or "NO REPLY")
        return STATE.set(state="error", text=text)
    if name == "notify":
        count = int(body.get("unread") or 1)
        notice = str(body.get("text") or NOTICE)
        STATE.set(state="idle", text="", unread=count, notice=notice)
        return STATE.snapshot()
    if name == "ask":
        reply = str(body.get("text") or DEMO_REPLY)
        threading.Thread(target=STATE.run_ask, args=(reply,), daemon=True).start()
        return STATE.snapshot()
    if name == "clear":
        return STATE.set(state="idle", text="", unread=0, notice="")
    STATE.bump()
    _ = token
    return STATE.snapshot()


def main() -> None:
    parser = argparse.ArgumentParser(description="smokeOS demo state server")
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=8766)
    parser.add_argument("--awtrix", default="http://127.0.0.1:8080")
    args = parser.parse_args()

    global STATE
    STATE = DemoState(args.awtrix)
    server = ThreadingHTTPServer((args.host, args.port), Handler)
    print(f"smokeOS demo server on http://{args.host}:{args.port}/smokeos/state", flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
