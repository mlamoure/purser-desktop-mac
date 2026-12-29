"""Checks a running synthetic server the way the app uses it: `scripts/serve check`.

Over HTTPS, trusting only the authority the connection link names: discovery, the whole sign-in,
a chart read, a refresh, the live socket with a change made by an agent, and the test controls.
"""

from __future__ import annotations

import base64
import hashlib
import html.parser
import http.client
import json
import os
import secrets
import socket
import ssl
import struct
import urllib.parse
from pathlib import Path

import seed

CALLBACK = "http://127.0.0.1:49152/callback"


class Forms(html.parser.HTMLParser):
    def __init__(self, text: str):
        super().__init__()
        self.actions: dict[str, str] = {}
        self.feed(text)

    def handle_starttag(self, tag, attrs):
        a = dict(attrs)
        if tag == "form":
            self.actions[a["id"]] = a["action"]


class Device:
    """One signed-in device, as the app is."""

    def __init__(self, info: dict):
        self.info = info
        self.port = info["https_port"]
        self.trust = ssl.create_default_context(cafile=str(Path(info["state"]) / "ca.pem"))
        self.cookies: dict[str, str] = {}
        self.access = self.refresh = ""

    def request(self, method: str, path: str, body: bytes | None = None, headers: dict | None = None):
        connection = http.client.HTTPSConnection("127.0.0.1", self.port, context=self.trust, timeout=60)
        sent = {"Cookie": "; ".join(f"{k}={v}" for k, v in self.cookies.items()), **(headers or {})}
        connection.request(method, path, body, sent)
        answer = connection.getresponse()
        data = answer.read()
        for cookie in answer.headers.get_all("Set-Cookie") or []:
            name, _, rest = cookie.partition("=")
            self.cookies[name] = rest.split(";", 1)[0]
        connection.close()
        return answer.status, answer.headers, data

    def form(self, path: str, **fields: str):
        return self.request("POST", path, urllib.parse.urlencode(fields).encode(),
                            {"Content-Type": "application/x-www-form-urlencoded"})

    def tokens(self, **fields: str) -> int:
        status, _, data = self.form("/oauth/token", client_id="purser-mac", **fields)
        if status == 200:
            answer = json.loads(data)
            self.access, self.refresh = answer["access_token"], answer["refresh_token"]
        return status

    def sign_in(self) -> None:
        verifier, state = secrets.token_urlsafe(48), secrets.token_urlsafe(12)
        challenge = base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest()).rstrip(b"=").decode()
        status, headers, _ = self.request("GET", "/oauth/authorize?" + urllib.parse.urlencode({
            "response_type": "code", "client_id": "purser-mac", "redirect_uri": CALLBACK, "state": state,
            "code_challenge": challenge, "code_challenge_method": "S256", "device_name": "Server check"}))
        assert (status, headers["Location"]) == (303, "/authorize"), (status, headers["Location"])
        page = Forms(self.request("GET", "/authorize")[2].decode())
        status, headers, _ = self.form(page.actions["password"], email=seed.ADMIN_EMAIL,
                                       password=seed.ADMIN_PASSWORD)
        assert status == 303, f"password refused: {status}"
        consent = self.request("GET", headers["Location"])[2].decode()
        assert "Purser for Mac on Server check will act as you" in consent, consent
        _, headers, _ = self.form(Forms(consent).actions["consent-form"], allow="true")
        back = dict(urllib.parse.parse_qsl(urllib.parse.urlsplit(headers["Location"]).query))
        assert back["state"] == state and back["iss"] == f"https://127.0.0.1:{self.port}", back
        assert self.tokens(grant_type="authorization_code", code=back["code"], redirect_uri=CALLBACK,
                           code_verifier=verifier) == 200

    def get(self, path: str):
        status, headers, data = self.request("GET", path, headers={"Authorization": f"Bearer {self.access}"})
        assert status == 200, f"GET {path}: {status} {data[:200]!r}"
        assert headers["Content-Type"].startswith("application/json"), f"GET {path}: {headers['Content-Type']}"
        return json.loads(data)

    def control(self, name: str, **body):
        status, _, data = self.request("POST", f"/_suite/{name}", json.dumps(body).encode(),
                                       {"X-Suite-Control": self.info["control_key"]})
        assert status == 200, f"control {name}: {status} {data[:200]!r}"
        return json.loads(data)


class Live:
    """The live socket, by hand: a text frame out, a text frame in."""

    def __init__(self, device: Device):
        raw = socket.create_connection(("127.0.0.1", device.port), timeout=30)
        self.sock = device.trust.wrap_socket(raw, server_hostname="127.0.0.1")
        key = base64.b64encode(os.urandom(16)).decode()
        self.sock.sendall((f"GET /live HTTP/1.1\r\nHost: 127.0.0.1:{device.port}\r\nUpgrade: websocket\r\n"
                           f"Connection: Upgrade\r\nSec-WebSocket-Key: {key}\r\n"
                           "Sec-WebSocket-Version: 13\r\n\r\n").encode())
        self.stream = self.sock.makefile("rb")
        assert b"101" in self.stream.readline()
        while self.stream.readline() not in (b"\r\n", b""):
            pass

    def send(self, message: dict) -> None:
        data, mask = json.dumps(message).encode(), os.urandom(4)
        assert len(data) < 65536
        size = bytes([0x80 | len(data)]) if len(data) < 126 else b"\xfe" + struct.pack(">H", len(data))
        self.sock.sendall(b"\x81" + size + mask + bytes(c ^ mask[i % 4] for i, c in enumerate(data)))

    def receive(self) -> dict:
        """The next message; a close is {"type": "close", "code": …}."""
        head, size = self.stream.read(2)
        if size == 126:
            size = struct.unpack(">H", self.stream.read(2))[0]
        elif size == 127:
            size = struct.unpack(">Q", self.stream.read(8))[0]
        data = self.stream.read(size)
        if head & 0x0F == 0x8:
            return {"type": "close", "code": struct.unpack(">H", data[:2])[0]}
        return json.loads(data)

    def until(self, kind: str) -> dict:
        while True:
            message = self.receive()
            if message["type"] == kind:
                return message
            assert message["type"] != "close", f"closed with {message['code']} before {kind}"


def step(name: str) -> None:
    print(f"ok    {name}", flush=True)


def check(info: dict) -> None:
    device = Device(info)
    found = json.loads(device.request("GET", "/.well-known/oauth-authorization-server")[2])
    assert found["issuer"] == f"https://127.0.0.1:{info['https_port']}", found
    assert found["purser_version"] == info["release"], found
    step("discovery")
    device.sign_in()
    step("sign-in")
    accounts = device.get("/accounts")
    account = next(a for a in accounts if a["name"] == seed.BIG_ACCOUNT)
    chart = device.get(f"/accounts/{account['id']}/charts/balance")
    assert chart["account_id"] == account["id"] and chart["points"], list(chart)
    step(f"chart read ({len(chart['points'])} points)")
    spent = device.refresh
    assert device.tokens(grant_type="refresh_token", refresh_token=spent) == 200 and device.refresh != spent
    step("refresh")

    live = Live(device)
    live.send({"type": "auth", "token": device.access})
    live.until("ready")
    live.send({"type": "subscribe", "id": "newest", "path": "/transactions",
               "query": {"account": account["id"], "limit": 5}})
    first = live.until("snapshot")
    assert first["status"] == 200, first
    written = device.control("write", agent=True, payee="Fourth Coffee")
    assert live.until("changed")["request_ids"]
    update = live.until("update")
    assert update["body"]["total"] == first["body"]["total"] + 1, (update["body"]["total"], written)
    device.control("cleanup")
    step("live socket, with a change by an agent")

    device.control("live", action="drop")
    while (last := live.receive())["type"] != "close":
        pass
    assert last["code"] == 1012, last
    step("dropped sockets")
    device.control("authority", action="swap")
    try:
        device.request("GET", "/.well-known/oauth-authorization-server")
        raise AssertionError("the swapped authority was accepted")
    except ssl.SSLCertVerificationError:
        step("swapped authority is refused")
    finally:
        device.trust.load_verify_locations(str(Path(info["state"]) / "alt-ca.pem"))
        device.control("authority", action="restore")

    def reads(who: Device) -> int:
        return who.request("GET", "/accounts", headers={"Authorization": f"Bearer {who.access}"})[0]

    other = Device(info)
    other.sign_in()
    socket_of_other = Live(other)
    socket_of_other.send({"type": "auth", "token": other.access})
    socket_of_other.until("ready")
    refused = device.request("POST", "/_suite/live", b'{"action": "revoke"}',
                             {"X-Suite-Control": info["control_key"]})
    assert refused[0] == 400 and reads(device) == 200, refused[0]
    # `spent` was replaced since, as a test's own token is once its app has started.
    device.control("live", action="revoke", token=spent)
    assert reads(device) == 401
    assert device.tokens(grant_type="refresh_token", refresh_token=device.refresh) == 400
    assert reads(other) == 200
    device.control("write", agent=True, payee="Fourth Coffee")
    socket_of_other.until("changed")  # its socket is still open
    device.control("cleanup")
    step("revoked device, and the other one stays signed in")
    device.control("live", action="revoke", all=True)
    assert reads(other) == 401
    step("every device revoked")
