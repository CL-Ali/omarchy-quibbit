"""Internet sync: sealing, chunking, STUN, the UDP link, and the real daemon."""
import json
import os
import random
import socket
import struct
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path

HERE = Path(__file__).parent
sys.path[:0] = [str(HERE), str(HERE.parent / "bin")]
import fake_ntfy  # noqa: E402
import quibbit_net as net  # noqa: E402

BRIDGE = HERE.parent / "bin/quibbit-bridge"
CODE = "TEST-CODE-2345"

# Sealing and the internet routes need python-cryptography. Skip them when it
# is missing so the rest of the suite still runs.
needs_cryptography = unittest.skipUnless(net.available(), "python-cryptography is not installed")


def local():
    return ["127.0.0.1"]


class Pieces(unittest.TestCase):
    @needs_cryptography
    def test_only_the_pairing_code_opens_a_message(self):
        blob = net.Box(CODE).pack({"k": "req", "id": "1"}, b"secret note")
        self.assertNotIn(b"secret", blob)
        self.assertEqual(net.Box("test code 2345").unpack(blob), ({"k": "req", "id": "1"}, b"secret note"))
        with self.assertRaises(net.NetError):
            net.Box("WRONG-CODE-2345").unpack(blob)
        with self.assertRaises(net.NetError):
            net.Box(CODE).unpack(blob[:-1] + bytes([blob[-1] ^ 1]))
        self.assertNotEqual(net.Box(CODE).topic("pc"), net.Box("WRONG-CODE-2345").topic("pc"))

    def test_large_messages_are_cut_and_rebuilt(self):
        blob = os.urandom(50_000)
        lines = net.chunks(blob)
        self.assertTrue(all(len(x) <= 4096 for x in lines))
        random.shuffle(lines)
        assembler = net.Assembler()
        got = [assembler.add(x) for x in lines + ["noise", "Q1.zz.0.1.x"]]
        self.assertEqual([g for g in got if g is not None], [blob])

    def test_stun_reply_gives_the_mapped_address(self):
        server = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        server.bind(("127.0.0.1", 0))

        def answer():
            data, addr = server.recvfrom(100)
            port = 54321 ^ (net.COOKIE >> 16)
            ip = struct.unpack("!I", socket.inet_aton("203.0.113.9"))[0] ^ net.COOKIE
            attr = struct.pack("!HHBBHI", 0x20, 8, 0, 1, port, ip)
            server.sendto(struct.pack("!HHI", 0x0101, len(attr), net.COOKIE) + data[8:20] + attr, addr)

        threading.Thread(target=answer, daemon=True).start()
        sock = net.new_socket()
        found = net.stun_query(sock, [f"127.0.0.1:{server.getsockname()[1]}"])
        self.assertEqual(found, ("203.0.113.9", 54321))
        sock.close()
        server.close()

    def test_link_delivers_through_heavy_packet_loss(self):
        a, b = net.new_socket(), net.new_socket()
        session = os.urandom(8)
        left = net.Link(a, session, ("127.0.0.1", b.getsockname()[1]))
        right = net.Link(b, session, ("127.0.0.1", a.getsockname()[1]))
        rng = random.Random(7)
        for link in (left, right):
            real = link.packet
            link.packet = lambda kind, payload=b"", real=real: rng.random() < 0.25 or real(kind, payload)
        up, down = os.urandom(300_000), os.urandom(120_000)
        got = []

        def other():
            got.append(right.receive(20))
            right.send(down)

        thread = threading.Thread(target=other)
        thread.start()
        left.send(up)
        self.assertEqual(left.receive(20), down)
        end = time.monotonic() + 20
        while thread.is_alive() and time.monotonic() < end:
            left.pump(0.05)  # keep answering until the other side saw the last receipt
        self.assertEqual(got, [up])
        a.close()
        b.close()


    def test_link_follows_a_proven_second_address(self):
        box, session = net.Box(CODE), os.urandom(8)
        first, second, here = net.new_socket(), net.new_socket(), net.new_socket()
        link = net.Link(here, session, ("127.0.0.1", first.getsockname()[1]))
        link.proves = lambda sealed: sealed == b"proof"
        target = ("127.0.0.1", here.getsockname()[1])

        def send(sock, kind, body):
            sock.sendto(net.HEAD.pack(b"QB", 1, kind, session) + body, target)
            link.pump(0.5)

        data = struct.pack("!III", 1, 0, 1) + b"hi"
        send(second, net.DATA_PKT, data)
        self.assertEqual(link.ready, [], "an unproven address is ignored")
        send(second, net.PUNCHED_PKT, b"forged")
        send(second, net.DATA_PKT, data)
        self.assertEqual(link.ready, [])
        send(second, net.PUNCHED_PKT, b"proof")
        send(second, net.DATA_PKT, data)
        self.assertEqual(link.ready, [b"hi"])
        self.assertEqual(link.peer[1], second.getsockname()[1])
        for sock in (first, second, here):
            sock.close()


@needs_cryptography
class Routes(unittest.TestCase):
    def setUp(self):
        self.server = fake_ntfy.Server().start()
        self.stop = threading.Event()
        self.calls = []
        self.state = Path(tempfile.mkdtemp()) / "net.json"

        def api(method, path, body, route):
            self.calls.append((method, path, route))
            return 200, body[::-1]

        self.listener = net.Listener(self.server.url, CODE, [], api, local, self.state, self.stop)
        threading.Thread(target=self.listener.run, daemon=True).start()

    def tearDown(self):
        self.stop.set()
        self.server.shutdown()
        self.server.server_close()

    def test_direct_connection_carries_several_requests(self):
        caller = net.Caller(self.server.url, CODE, [], local)
        self.assertTrue(caller.connect())
        asked = self.server.requests
        for size in (10, 200_000, 0):
            body = os.urandom(size)
            self.assertEqual(caller.request("POST", "/api/v1/sync", body), (200, body[::-1]))
        self.assertEqual(self.server.requests, asked, "direct data must not touch the server")
        self.assertEqual({c[2] for c in self.calls}, {"internet-direct"})
        caller.close()

    def test_relay_answers_when_there_is_no_direct_path(self):
        caller = net.Caller(self.server.url, CODE, [], local)
        body = os.urandom(30_000)
        self.assertEqual(caller.request("POST", "/api/v1/sync", body), (200, body[::-1]))
        self.assertEqual(self.calls, [("POST", "/api/v1/sync", "internet-relay")])
        self.assertNotIn("sync", "".join(m["message"] for m in self.server.messages))

    def test_replayed_and_foreign_requests_are_ignored(self):
        box = net.Box(CODE)
        blob = box.pack({"k": "req", "id": "abc", "m": "POST", "p": "/x", "ts": time.time()}, b"1")
        stale = box.pack({"k": "req", "id": "old", "m": "POST", "p": "/x", "ts": time.time() - 90_000}, b"1")
        foreign = net.Box("WRONG-CODE-2345").pack({"k": "req", "id": "zz", "m": "POST", "p": "/x", "ts": time.time()})
        for item in (blob, blob, stale, foreign):
            net.Ntfy(self.server.url).publish(box.topic("pc"), item)
        time.sleep(1.5)
        self.assertEqual(len(self.calls), 1)


@needs_cryptography
class RealDaemon(unittest.TestCase):
    def test_a_far_away_phone_syncs_with_the_daemon(self):
        server = fake_ntfy.Server().start()
        root = Path(tempfile.mkdtemp())
        env = {**os.environ, "XDG_DATA_HOME": str(root / "data"), "XDG_CONFIG_HOME": str(root / "config")}
        (root / "config/quibbit-bridge").mkdir(parents=True)
        (root / "config/quibbit-bridge/config.json").write_text(json.dumps({
            "http_port": 47981, "udp_port": 47982, "sync_secret": CODE, "notifications": False,
            "tailscale_sync": False, "lan_udp_sync": False, "relay_url": server.url, "stun_servers": []}))

        def cli(*args):
            return json.loads(subprocess.check_output([sys.executable, str(BRIDGE), *args, "--json"], env=env))

        cli("tasks", "add", "made on the computer")
        daemon = subprocess.Popen([sys.executable, str(BRIDGE), "daemon"], env=env,
                                  stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        try:
            time.sleep(1.5)
            for number, direct in ((1, True), (2, False)):
                caller = net.Caller(server.url, CODE, [], local)
                if direct:
                    self.assertTrue(caller.connect())
                phone = {"schemaVersion": 2, "deviceId": "phone_t", "deviceName": "phone", "rev": number, "notes": [],
                         "goals": [], "habits": {}, "tombstones": {}, "tasks": [{
                             "id": f"177939568924802{number}", "title": f"from phone {number}",
                             "createdAt": "2026-11-30T10:00:00Z", "updatedAt": "2026-11-30T10:00:00Z"}]}
                status, raw = caller.request("POST", "/api/v1/sync", json.dumps(phone).encode())
                reply = json.loads(raw)
                self.assertEqual(status, 200)
                self.assertIn("made on the computer", [t["title"] for t in reply["snapshot"]["tasks"]])
                self.assertEqual(reply["netRelay"], server.url)
                self.assertIn(f"from phone {number}", [t["title"] for t in cli("tasks", "list")])
                peer = cli("status")["peers"][0]
                self.assertEqual(peer["transport"], "internet-direct" if direct else "internet-relay")
                caller.close()
        finally:
            daemon.terminate()
            daemon.wait(10)
            server.shutdown()
            server.server_close()


if __name__ == "__main__":
    unittest.main()
