"""Quibbit sync over the internet.

Two routes between devices that are not on the same network:

* direct: both ask a STUN server for their public address, swap addresses
  through the signal server, punch through NAT and talk over UDP;
* relay: the same messages travel through the signal server (any ntfy server).

Everything that leaves a device is sealed with AES-256-GCM using a key made
from the pairing code, so the signal server only sees unreadable text.

The wire format is shared with the phone app (lib/services/internet_sync.dart).
"""
from __future__ import annotations

import base64
import gzip
import hashlib
import hmac
import json
import os
import re
import socket
import ssl
import struct
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path
from typing import Any, Callable, Iterator

import quibbit_fs

SALT = b"quibbit-net-v1"
KDF_ROUNDS = 100_000
CHUNK = 3800                      # ntfy accepts 4096 bytes per message
PART = 1100                       # UDP payload per packet, below common MTUs
WINDOW = 64
RESEND_SEC = 0.3
STALL_SEC = 12.0
LINK_IDLE_SEC = 90.0
OFFER_MAX_AGE = 120
REQUEST_MAX_AGE = 12 * 3600       # ntfy keeps messages this long
MAX_BLOB = 20 * 1024 * 1024
COOKIE = 0x2112A442

DATA_PKT, ACK_PKT, PING_PKT, PUNCH_PKT, PUNCHED_PKT = 1, 2, 3, 4, 5
HEAD = struct.Struct("!2sBB8s")   # magic, version, type, session
Api = Callable[[str, str, bytes], "tuple[int, bytes]"]


class NetError(RuntimeError):
    pass


def available() -> bool:
    try:
        from cryptography.hazmat.primitives.ciphers.aead import AESGCM  # noqa: F401
    except ImportError:
        return False
    return True


# ---------------------------------------------------------------- sealing ---

class Box:
    def __init__(self, code: str):
        clean = re.sub(r"[^A-Z0-9]", "", str(code or "").upper())
        if len(clean) < 8:
            raise NetError("pairing code missing")
        self.key = hashlib.pbkdf2_hmac("sha256", clean.encode(), SALT, KDF_ROUNDS, 32)

    def topic(self, role: str) -> str:
        """Unguessable without the pairing code; role is "pc" or "ph"."""
        return "qb" + hmac.new(self.key, b"topic", hashlib.sha256).hexdigest()[:30] + role

    def seal(self, plain: bytes, nonce: bytes | None = None) -> bytes:
        from cryptography.hazmat.primitives.ciphers.aead import AESGCM
        nonce = nonce or os.urandom(12)
        return nonce + AESGCM(self.key).encrypt(nonce, plain, SALT)

    def open(self, sealed: bytes) -> bytes:
        from cryptography.exceptions import InvalidTag
        from cryptography.hazmat.primitives.ciphers.aead import AESGCM
        try:
            return AESGCM(self.key).decrypt(sealed[:12], sealed[12:], SALT)
        except (InvalidTag, ValueError) as exc:
            raise NetError("message was not made with this pairing code") from exc

    def pack(self, header: dict[str, Any], body: bytes = b"") -> bytes:
        head = json.dumps(header, separators=(",", ":")).encode()
        return self.seal(gzip.compress(struct.pack("!I", len(head)) + head + body, 6))

    def unpack(self, blob: bytes) -> tuple[dict[str, Any], bytes]:
        try:
            raw = gzip.decompress(self.open(blob))
            n = struct.unpack("!I", raw[:4])[0]
            return json.loads(raw[4:4 + n]), raw[4 + n:]
        except (OSError, EOFError, ValueError, struct.error) as exc:
            raise NetError("damaged message") from exc


# ----------------------------------------------------------- signal server ---

def chunks(blob: bytes) -> list[str]:
    text = base64.b64encode(blob).decode()
    mid = os.urandom(6).hex()
    parts = [text[i:i + CHUNK] for i in range(0, len(text), CHUNK)] or [""]
    return [f"Q1.{mid}.{i}.{len(parts)}.{part}" for i, part in enumerate(parts)]


class Assembler:
    def __init__(self) -> None:
        self.parts: dict[str, dict[int, str]] = {}

    def add(self, message: str) -> bytes | None:
        m = re.fullmatch(r"Q1\.([0-9a-f]{12})\.(\d+)\.(\d+)\.([A-Za-z0-9+/=]*)", message or "")
        if not m:
            return None
        mid, i, n = m[1], int(m[2]), int(m[3])
        if not 0 <= i < n or n * CHUNK > MAX_BLOB * 2:
            return None
        got = self.parts.setdefault(mid, {})
        got[i] = m[4]
        while len(self.parts) > 20:
            self.parts.pop(next(iter(self.parts)))
        if len(got) < n:
            return None
        self.parts.pop(mid, None)
        try:
            return base64.b64decode("".join(got[k] for k in range(n)), validate=True)
        except (ValueError, KeyError):
            return None


class Ntfy:
    def __init__(self, server: str):
        self.server = server.rstrip("/")

    def publish(self, topic: str, blob: bytes, stop: threading.Event | None = None) -> None:
        for line in chunks(blob):
            for attempt in range(8):
                req = urllib.request.Request(
                    f"{self.server}/{topic}", data=line.encode(), method="POST",
                    headers={"Firebase": "no", "Content-Type": "text/plain", "User-Agent": "quibbit"})
                try:
                    with urllib.request.urlopen(req, timeout=15):
                        break
                except urllib.error.HTTPError as exc:
                    if exc.code != 429 or attempt == 7:
                        raise NetError(f"signal server said HTTP {exc.code}") from exc
                except OSError as exc:
                    if attempt >= 2:
                        raise NetError(f"cannot reach the signal server: {exc}") from exc
                # The server allows one request every few seconds once its burst is used.
                if (stop or threading.Event()).wait(min(2 + attempt * 2, 10)):
                    raise NetError("stopped")

    def stream(self, topic: str, since: str | int, timeout: float = 100) -> Iterator[dict[str, Any]]:
        """Messages as they arrive, over a WebSocket (many proxies hold back HTTP streams).

        The server pings about every 45 s, so a longer silence means a dead link.
        """
        for text in websocket_texts(f"{self.server}/{topic}/ws?since={since}", timeout):
            try:
                item = json.loads(text)
            except ValueError:
                continue
            if item.get("event") == "message":
                yield item


def _read_exact(reader: Any, n: int) -> bytes:
    data = reader.read(n)
    if data is None or len(data) < n:
        raise OSError("connection closed")
    return data


def websocket_texts(url: str, timeout: float) -> Iterator[str]:
    """The text messages of a WebSocket (RFC 6455, receive side only)."""
    u = urllib.parse.urlsplit(url)
    secure = u.scheme == "https"
    raw = socket.create_connection((u.hostname or "", u.port or (443 if secure else 80)), timeout=15)
    sock = raw
    try:
        if secure:
            sock = ssl.create_default_context().wrap_socket(raw, server_hostname=u.hostname)
        sock.settimeout(timeout)
        key = base64.b64encode(os.urandom(16)).decode()
        sock.sendall((f"GET {u.path}?{u.query} HTTP/1.1\r\nHost: {u.netloc}\r\nUpgrade: websocket\r\n"
                      f"Connection: Upgrade\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: {key}\r\n"
                      "User-Agent: quibbit\r\n\r\n").encode())
        reader = sock.makefile("rb")
        status = reader.readline()
        if b" 101 " not in status:
            raise OSError(f"signal server refused the connection: {status.decode(errors='replace').strip()}")
        while reader.readline() not in (b"\r\n", b""):
            pass
        message = b""
        while True:
            first, second = _read_exact(reader, 2)
            n = second & 0x7F
            if n >= 126:
                n = int.from_bytes(_read_exact(reader, 2 if n == 126 else 8), "big")
            if n > 1 << 20:
                raise OSError("message too large")
            mask = _read_exact(reader, 4) if second & 0x80 else b""
            data = _read_exact(reader, n)
            if mask:
                data = bytes(c ^ mask[i % 4] for i, c in enumerate(data))
            op = first & 0x0F
            if op == 8:
                return
            if op == 9:  # ping: answer with a masked pong
                m = os.urandom(4)
                sock.sendall(bytes([0x8A, 0x80 | len(data)]) + m + bytes(c ^ m[i % 4] for i, c in enumerate(data)))
                continue
            if op in (0, 1):
                message += data
                if first & 0x80:
                    yield message.decode("utf-8", "replace")
                    message = b""
    finally:
        sock.close()


# ------------------------------------------------------------------- STUN ---

def parse_servers(servers: list[str]) -> list[tuple[str, int]]:
    out = []
    for item in servers or []:
        host, _, port = str(item).rpartition(":")
        if host and port.isdigit():
            out.append((host, int(port)))
    return out


def stun_query(sock: socket.socket, servers: list[str], timeout: float = 1.5) -> tuple[str, int] | None:
    """This socket's address as the internet sees it (RFC 5389 binding request)."""
    for server in parse_servers(servers):
        tid = os.urandom(12)
        try:
            sock.sendto(struct.pack("!HHI", 1, 0, COOKIE) + tid, server)
            end = time.monotonic() + timeout
            while time.monotonic() < end:
                sock.settimeout(max(0.05, end - time.monotonic()))
                data, _ = sock.recvfrom(2048)
                found = parse_stun(data, tid)
                if found:
                    return found
        except OSError:
            continue
    return None


def parse_stun(data: bytes, tid: bytes) -> tuple[str, int] | None:
    if len(data) < 20 or data[8:20] != tid or data[:2] != b"\x01\x01":
        return None
    i = 20
    while i + 4 <= len(data):
        kind, n = struct.unpack("!HH", data[i:i + 4])
        value = data[i + 4:i + 4 + n]
        if kind in (0x0020, 0x0001) and len(value) >= 8 and value[1] == 1:
            port, addr = struct.unpack("!HI", value[2:8])
            if kind == 0x0020:
                port ^= COOKIE >> 16
                addr ^= COOKIE
            return socket.inet_ntoa(struct.pack("!I", addr)), port
        i += 4 + n + (-n % 4)
    return None


# -------------------------------------------------------------- UDP link ---

class Link:
    """Reliable, ordered-enough delivery of whole blobs over one punched UDP path."""

    def __init__(self, sock: socket.socket, session: bytes, peer: tuple[str, int]):
        self.sock, self.session, self.peer = sock, session, peer
        # Two devices can reach each other over several paths (Wi-Fi, VPN, NAT) and
        # each side may pick a different one, so any proven address is accepted.
        self.known = {peer}
        self.proves: Callable[[bytes], bool] = lambda _hello: False
        self.incoming: dict[int, dict[int, bytes]] = {}
        self.ready: list[bytes] = []
        self.finished: dict[int, int] = {}      # msgid -> number of parts
        self.acked: dict[int, set[int]] = {}
        self.next_id = int.from_bytes(os.urandom(3), "big")
        self.last_heard = time.monotonic()
        self.punch_reply = b""

    def packet(self, kind: int, payload: bytes = b"") -> None:
        self._send_to(self.peer, kind, payload)

    def _send_to(self, addr: tuple[str, int], kind: int, payload: bytes) -> None:
        try:
            self.sock.sendto(HEAD.pack(b"QB", 1, kind, self.session) + payload, addr)
        except OSError:
            pass

    def pump(self, wait: float) -> None:
        """Handle whatever arrives within `wait` seconds (returns after the first batch)."""
        self.sock.settimeout(max(0.001, wait))
        try:
            data, addr = self.sock.recvfrom(2048)
        except OSError:
            return
        self._handle(data, addr)
        self.sock.settimeout(0.0)
        for _ in range(WINDOW * 2):
            try:
                data, addr = self.sock.recvfrom(2048)
            except OSError:
                break
            self._handle(data, addr)

    def _handle(self, data: bytes, addr: tuple[str, int]) -> None:
        if len(data) < HEAD.size:
            return
        magic, version, kind, session = HEAD.unpack_from(data)
        if magic != b"QB" or version != 1 or session != self.session:
            return
        body = data[HEAD.size:]
        if kind in (PUNCH_PKT, PUNCHED_PKT):
            if addr not in self.known:
                if not self.proves(body):
                    return
                self.known.add(addr)
            self.last_heard = time.monotonic()
            if kind == PUNCH_PKT and self.punch_reply:
                self._send_to(addr, PUNCHED_PKT, self.punch_reply)
            return
        if addr not in self.known:
            if self.punch_reply:  # ask this address to prove itself
                self._send_to(addr, PUNCH_PKT, self.punch_reply)
            return
        self.peer = addr
        self.last_heard = time.monotonic()
        if kind == DATA_PKT and len(body) >= 12:
            mid, seq, total = struct.unpack_from("!III", body)
            if mid in self.finished:
                self._ack(mid, self.finished[mid], set())
                return
            if not 0 <= seq < total <= MAX_BLOB // PART + 1:
                return
            got = self.incoming.setdefault(mid, {})
            got[seq] = body[12:]
            if len(got) == total:
                self.ready.append(b"".join(got[i] for i in range(total)))
                self.finished[mid] = total
                del self.incoming[mid]
                self._ack(mid, total, set())
            else:
                base = 0
                while base in got:
                    base += 1
                self._ack(mid, base, {s for s in got if base < s <= base + 256})
        elif kind == ACK_PKT and len(body) >= 40:
            mid, base = struct.unpack_from("!II", body)
            have = self.acked.get(mid)
            if have is None:
                return
            have.update(range(base))
            bits = int.from_bytes(body[8:40], "big")
            have.update(base + 1 + i for i in range(256) if bits >> i & 1)

    def _ack(self, mid: int, base: int, extra: set[int]) -> None:
        bits = 0
        for s in extra:
            bits |= 1 << (s - base - 1)
        self.packet(ACK_PKT, struct.pack("!II", mid, base) + bits.to_bytes(32, "big"))

    def send(self, blob: bytes, stop: threading.Event | None = None) -> None:
        if len(blob) > MAX_BLOB:
            raise NetError("too large to send")
        self.next_id = (self.next_id + 1) & 0xFFFFFFFF
        mid = self.next_id
        parts = [blob[i:i + PART] for i in range(0, len(blob), PART)] or [b""]
        have: set[int] = set()
        self.acked[mid] = have
        sent_at: dict[int, float] = {}
        progress, last_count = time.monotonic(), 0
        try:
            while len(have) < len(parts):
                if stop is not None and stop.is_set():
                    raise NetError("stopped")
                now, in_flight = time.monotonic(), 0
                for seq, part in enumerate(parts):
                    if seq in have:
                        continue
                    if in_flight >= WINDOW:
                        break
                    in_flight += 1
                    if now - sent_at.get(seq, 0) >= RESEND_SEC:
                        self.packet(DATA_PKT, struct.pack("!III", mid, seq, len(parts)) + part)
                        sent_at[seq] = now
                self.pump(0.02)
                if len(have) > last_count:
                    progress, last_count = time.monotonic(), len(have)
                elif time.monotonic() - progress > STALL_SEC:
                    raise NetError("the direct connection stopped answering")
        finally:
            self.acked.pop(mid, None)

    def receive(self, timeout: float, stop: threading.Event | None = None) -> bytes | None:
        end = time.monotonic() + timeout
        while not self.ready:
            if time.monotonic() >= end or (stop is not None and stop.is_set()):
                return None
            self.pump(min(0.25, max(0.001, end - time.monotonic())))
        return self.ready.pop(0)


def punch(sock: socket.socket, box: Box, session: bytes, role: str,
          candidates: list[list[Any]], timeout: float = 8.0) -> Link | None:
    """Both sides send to every address of the other until one gets through."""
    targets = []
    for item in candidates[:12]:
        try:
            targets.append((socket.inet_ntoa(socket.inet_aton(str(item[0]))), int(item[1])))
        except (OSError, ValueError, TypeError, IndexError):
            continue
    mine = box.pack({"s": session.hex(), "from": role})
    hello = HEAD.pack(b"QB", 1, PUNCH_PKT, session) + mine
    def proves(sealed: bytes) -> bool:
        try:
            head, _ = box.unpack(sealed)
        except NetError:
            return False
        return head.get("s") == session.hex() and head.get("from") not in (None, role)

    end, next_send = time.monotonic() + timeout, 0.0
    while time.monotonic() < end:
        if time.monotonic() >= next_send:
            for t in targets:
                try:
                    sock.sendto(hello, t)
                except OSError:
                    pass
            next_send = time.monotonic() + 0.2
        sock.settimeout(0.1)
        try:
            data, addr = sock.recvfrom(2048)
        except OSError:
            continue
        if len(data) <= HEAD.size:
            continue
        magic, version, kind, got = HEAD.unpack_from(data)
        if magic != b"QB" or version != 1 or got != session or kind not in (PUNCH_PKT, PUNCHED_PKT):
            continue
        if not proves(data[HEAD.size:]):
            continue
        link = Link(sock, session, addr)
        link.punch_reply, link.proves = mine, proves
        # Answer a few times: the other side may still be waiting to hear us.
        for _ in range(3):
            link.packet(PUNCHED_PKT, mine)
        return link
    return None


def candidates_for(sock: socket.socket, stun_servers: list[str], local_ips: list[str]) -> list[list[Any]]:
    port = sock.getsockname()[1]
    out: list[list[Any]] = []
    public = stun_query(sock, stun_servers)
    if public:
        out.append([public[0], public[1]])
    out.extend([ip, port] for ip in local_ips)
    return out


def new_socket() -> socket.socket:
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    for opt in (socket.SO_RCVBUF, socket.SO_SNDBUF):
        try:
            sock.setsockopt(socket.SOL_SOCKET, opt, 1 << 20)
        except OSError:
            pass
    sock.bind(("0.0.0.0", 0))
    return sock


# --------------------------------------------------------------- computer ---

class Listener:
    """Runs on the computer: answers connection offers and relayed requests."""

    def __init__(self, server: str, code: str, stun_servers: list[str], api: Api,
                 local_ips: Callable[[], list[str]], state_file: Path,
                 stop: threading.Event, log: Callable[[str], None] = lambda _m: None):
        self.box, self.ntfy = Box(code), Ntfy(server)
        self.stun_servers, self.api, self.local_ips = stun_servers, api, local_ips
        self.state_file, self.stop, self.log = state_file, stop, log
        self.lock = threading.Lock()
        if state_file.exists():
            quibbit_fs.ensure_private_dir(state_file.parent)
            quibbit_fs.ensure_private_file(state_file)
        try:
            self.state = json.loads(state_file.read_text())
        except (OSError, ValueError):
            self.state = {}
        self.state.setdefault("since", int(time.time()) - OFFER_MAX_AGE)
        self.state.setdefault("seen", [])

    def _remember(self, key: str) -> bool:
        """False when this request was handled before (a replay or a re-read)."""
        with self.lock:
            if key in self.state["seen"]:
                return False
            self.state["seen"] = (self.state["seen"] + [key])[-400:]
            self._save()
            return True

    def _save(self) -> None:
        try:
            quibbit_fs.write_private_text(self.state_file, json.dumps(self.state))
        except OSError:
            pass

    def run(self) -> None:
        delay = 2.0
        while not self.stop.is_set():
            try:
                assembler = Assembler()
                for item in self.ntfy.stream(self.box.topic("pc"), self.state["since"]):
                    delay = 2.0
                    if self.stop.is_set():
                        return
                    blob = assembler.add(item.get("message", ""))
                    if blob is None:
                        continue
                    with self.lock:
                        self.state["since"] = max(self.state["since"], int(item.get("time", 0)) - 60)
                    self.handle(blob)
            except OSError as exc:
                self.log(f"internet sync: signal server unreachable ({exc})")
            if self.stop.wait(delay):
                return
            delay = min(delay * 2, 60.0)

    def handle(self, blob: bytes) -> None:
        try:
            head, body = self.box.unpack(blob)
        except NetError:
            return
        kind, rid = head.get("k"), str(head.get("id") or "")
        age = abs(time.time() - float(head.get("ts") or 0))
        if not rid:
            return
        if kind == "offer" and age <= OFFER_MAX_AGE and self._remember("o" + rid):
            threading.Thread(target=self._direct, args=(head,), daemon=True, name="net-direct").start()
        elif kind == "req" and age <= REQUEST_MAX_AGE and self._remember("r" + rid):
            try:
                self.ntfy.publish(self.box.topic("ph"), self._answer(head, body, "internet-relay"), self.stop)
            except NetError as exc:
                self.log(f"internet sync: relay reply failed ({exc})")

    def _answer(self, head: dict[str, Any], body: bytes, route: str) -> bytes:
        try:
            status, out = self.api(str(head.get("m")), str(head.get("p")), body, route)
        except Exception as exc:  # one bad request must not stop the listener
            self.log(f"internet sync: request failed ({exc!r})")
            status, out = 500, b""
        return self.box.pack({"k": "res", "id": head.get("id"), "s": status, "ts": time.time()}, out)

    def _direct(self, offer: dict[str, Any]) -> None:
        try:
            session = bytes.fromhex(str(offer["id"]))
        except (ValueError, KeyError):
            return
        if len(session) != 8:
            return
        sock = new_socket()
        try:
            mine = candidates_for(sock, self.stun_servers, self.local_ips())
            self.ntfy.publish(self.box.topic("ph"), self.box.pack(
                {"k": "answer", "id": offer["id"], "c": mine, "ts": time.time()}), self.stop)
            link = punch(sock, self.box, session, "pc", offer.get("c") or [])
            if not link:
                self.log("internet sync: no direct path, the phone will use the relay")
                return
            self.log(f"internet sync: direct connection from {link.peer[0]}")
            while not self.stop.is_set() and time.monotonic() - link.last_heard < LINK_IDLE_SEC:
                blob = link.receive(1.0, self.stop)
                if blob is None:
                    continue
                head, body = self.box.unpack(blob)
                if head.get("k") == "req":
                    link.send(self._answer(head, body, "internet-direct"), self.stop)
            link.pump(0.1)
        except NetError as exc:
            self.log(f"internet sync: {exc}")
        finally:
            sock.close()


# ------------------------------------------------------------------ caller ---

class Caller:
    """The side that asks (the phone does the same in Dart); used by tests."""

    def __init__(self, server: str, code: str, stun_servers: list[str],
                 local_ips: Callable[[], list[str]]):
        self.box, self.ntfy = Box(code), Ntfy(server)
        self.stun_servers, self.local_ips = stun_servers, local_ips
        self.link: Link | None = None

    def _wait(self, match: Callable[[dict[str, Any]], bool], since: int, timeout: float) -> tuple[dict[str, Any], bytes] | None:
        # One open subscription, not repeated polling: the server limits requests.
        end = time.monotonic() + timeout
        assembler = Assembler()
        try:
            for item in self.ntfy.stream(self.box.topic("ph"), since, timeout):
                blob = assembler.add(item.get("message", ""))
                if blob is not None:
                    try:
                        head, body = self.box.unpack(blob)
                    except NetError:
                        continue
                    if match(head):
                        return head, body
                if time.monotonic() >= end:
                    break
        except OSError:
            pass
        return None

    def connect(self, timeout: float = 12.0) -> bool:
        session = os.urandom(8)
        sock = new_socket()
        since = int(time.time()) - 30
        offer = {"k": "offer", "id": session.hex(), "ts": time.time(),
                 "c": candidates_for(sock, self.stun_servers, self.local_ips())}
        self.ntfy.publish(self.box.topic("pc"), self.box.pack(offer))
        got = self._wait(lambda h: h.get("k") == "answer" and h.get("id") == session.hex(), since, timeout)
        link = punch(sock, self.box, session, "ph", got[0].get("c") or []) if got else None
        if not link:
            sock.close()
            return False
        self.link = link
        return True

    def request(self, method: str, path: str, body: bytes = b"", timeout: float = 40.0) -> tuple[int, bytes]:
        rid = os.urandom(8).hex()
        blob = self.box.pack({"k": "req", "id": rid, "m": method, "p": path, "ts": time.time()}, body)
        if self.link:
            self.link.send(blob)
            end = time.monotonic() + timeout
            while time.monotonic() < end:
                reply = self.link.receive(end - time.monotonic())
                if reply is None:
                    break
                head, out = self.box.unpack(reply)
                if head.get("id") == rid:
                    return int(head["s"]), out
            raise NetError("no answer over the direct connection")
        since = int(time.time()) - 30
        self.ntfy.publish(self.box.topic("pc"), blob)
        got = self._wait(lambda h: h.get("k") == "res" and h.get("id") == rid, since, timeout)
        if not got:
            raise NetError("the computer did not answer through the relay")
        return int(got[0]["s"]), got[1]

    def close(self) -> None:
        if self.link:
            self.link.sock.close()
            self.link = None
