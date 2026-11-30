#!/usr/bin/env python3
"""The computer side of internet sync with a stand-in signal server, for the phone's tests."""
import sys
import tempfile
import threading
from pathlib import Path

sys.dont_write_bytecode = True
HERE = Path(__file__).parent
sys.path[:0] = [str(HERE), str(HERE.parent / "bin")]
import fake_ntfy  # noqa: E402
import quibbit_net as net  # noqa: E402

CODE = "TEST-CODE-2345"
server = fake_ntfy.Server().start()
listener = net.Listener(server.url, CODE, [], lambda m, p, body, route: (200, route.encode() + b"|" + body[::-1]),
                        lambda: ["127.0.0.1"], Path(tempfile.mkdtemp()) / "net.json", threading.Event())
threading.Thread(target=listener.run, daemon=True).start()
box = net.Box(CODE)
print(server.url, box.topic("pc"), box.seal(b"quibbit", bytes(range(12))).hex(), flush=True)
sys.stdin.read()  # run until the test closes the pipe
