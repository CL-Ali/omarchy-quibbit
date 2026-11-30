"""Mouse input through the compositor's virtual-pointer protocol (no extra packages)."""
import os
import socket
import struct
import time

BTN_LEFT, BTN_RIGHT = 0x110, 0x111


class Pointer:
    def __init__(self, width: int, height: int):
        self.size = (width, height)
        path = os.path.join(os.environ["XDG_RUNTIME_DIR"], os.environ.get("WAYLAND_DISPLAY", "wayland-1"))
        self.sock = socket.socket(socket.AF_UNIX)
        self.sock.connect(path)
        self.sock.settimeout(5)
        self.buf = b""
        self.last_id = 1
        registry = self._new()
        self._send(1, 1, struct.pack("<I", registry))
        manager = None
        for name, interface in self._globals(registry):
            if interface == "zwlr_virtual_pointer_manager_v1":
                manager = self._new()
                raw = interface.encode() + b"\0"
                pad = raw + b"\0" * (-len(raw) % 4)
                self._send(registry, 0, struct.pack("<II", name, len(raw)) + pad + struct.pack("<II", 1, manager))
        if manager is None:
            raise RuntimeError("compositor has no virtual pointer support")
        self.id = self._new()
        self._send(manager, 0, struct.pack("<II", 0, self.id))

    def _new(self) -> int:
        self.last_id += 1
        return self.last_id

    def _send(self, obj: int, opcode: int, body: bytes = b"") -> None:
        self.sock.sendall(struct.pack("<II", obj, ((8 + len(body)) << 16) | opcode) + body)

    def _globals(self, registry: int):
        done = self._new()
        self._send(1, 0, struct.pack("<I", done))
        found = []
        while True:
            while len(self.buf) >= 8:
                obj, head = struct.unpack_from("<II", self.buf)
                size, opcode = head >> 16, head & 0xFFFF
                if len(self.buf) < size:
                    break
                body, self.buf = self.buf[8:size], self.buf[size:]
                if obj == done:
                    return found
                if obj == registry and opcode == 0:
                    name, length = struct.unpack_from("<II", body)
                    found.append((name, body[8:8 + length - 1].decode()))
            self.buf += self.sock.recv(65536)

    @staticmethod
    def _now() -> int:
        return int(time.monotonic() * 1000) & 0xFFFFFFFF

    def move(self, x: int, y: int) -> None:
        self._send(self.id, 1, struct.pack("<IIIII", self._now(), int(x), int(y), *self.size))
        self._send(self.id, 4)
        time.sleep(0.15)

    def click(self, x: int, y: int, button: int = BTN_LEFT) -> None:
        self.move(x - 2, y)
        self.move(x, y)
        for state in (1, 0):
            self._send(self.id, 2, struct.pack("<III", self._now(), button, state))
            self._send(self.id, 4)
            time.sleep(0.06)
