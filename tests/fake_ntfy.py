#!/usr/bin/env python3
"""A tiny stand-in for an ntfy server, for tests: publish and streamed subscribe."""
import base64
import hashlib
import http.server
import json
import socketserver
import threading
import time
import urllib.parse
import uuid


class Server(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True

    def __init__(self, port: int = 0):
        super().__init__(("127.0.0.1", port), Handler)
        self.messages: list[dict] = []
        self.changed = threading.Condition()
        self.requests = 0

    @property
    def url(self) -> str:
        return f"http://127.0.0.1:{self.server_address[1]}"

    def start(self) -> "Server":
        threading.Thread(target=self.serve_forever, daemon=True).start()
        return self

    def handle_error(self, request, client_address):
        pass  # subscribers hang up when they have what they need


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *_a):
        pass

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", "0"))).decode()
        if len(body) > 4096:
            self.send_response(413)
            self.end_headers()
            return
        with self.server.changed:
            self.server.requests += 1
            self.server.messages.append({"id": uuid.uuid4().hex[:12], "time": int(time.time()), "event": "message",
                                         "topic": self.path.strip("/"), "message": body})
            self.server.changed.notify_all()
        self.send_response(200)
        self.send_header("Content-Length", "2")
        self.end_headers()
        self.wfile.write(b"{}")

    def do_GET(self):
        url = urllib.parse.urlparse(self.path)
        topic = url.path.strip("/").removesuffix("/ws")
        since = int(urllib.parse.parse_qs(url.query).get("since", ["0"])[0] or 0)
        self.server.requests += 1
        key = self.headers.get("Sec-WebSocket-Key", "")
        accept = base64.b64encode(hashlib.sha1((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()).digest())
        self.wfile.write(b"HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
                         b"Sec-WebSocket-Accept: " + accept + b"\r\n\r\n")
        sent = 0
        try:
            while True:
                with self.server.changed:
                    if sent >= len(self.server.messages):
                        self.server.changed.wait(1.0)
                    new = self.server.messages[sent:]
                    sent += len(new)
                lines = [m for m in new if m["topic"] == topic and m["time"] >= since]
                for m in lines or [{"event": "keepalive"}]:
                    data = json.dumps(m).encode()
                    size = bytes([len(data)]) if len(data) < 126 else b"\x7e" + len(data).to_bytes(2, "big")
                    self.wfile.write(b"\x81" + size + data)
                self.wfile.flush()
        except OSError:
            pass
        self.close_connection = True


if __name__ == "__main__":
    server = Server()
    print(server.url, flush=True)
    server.serve_forever()
