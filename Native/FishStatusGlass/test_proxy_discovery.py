"""Exercise real discovery sockets against loopback fixtures, never the Internet."""
import argparse
import json
from pathlib import Path
import socket
import socketserver
import subprocess
import threading
import time
import unittest

BINARY = None


class Server(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True


class Handler(socketserver.BaseRequestHandler):
    def handle(self):
        self.request.settimeout(1)
        try:
            data = self.request.recv(4096)
            mode = self.server.mode
            if mode in ('socks', 'auth'):
                self.request.sendall(b'\x05\x00' if mode == 'socks' and data == b'\x05\x01\x00' else b'\x05\x02')
                return
            if mode == 'silent':
                time.sleep(1)
                return
            if mode == 'web':
                self.request.sendall(b'HTTP/1.1 200 OK\r\nContent-Length: 4\r\n\r\nweb!')
                return
            if not data.startswith(b'CONNECT '):
                self.request.sendall(b'HTTP/1.1 400 Bad Request\r\n\r\n')
                return
            while b'\r\n\r\n' not in data and len(data) < 4096:
                data += self.request.recv(4096)
            address = data.split(b' ', 2)[1].decode()
            host, port = address.rsplit(':', 1)
            if host != '127.0.0.1':
                raise AssertionError('Probe attempted a non-loopback CONNECT')
            self.server.destinations.append((host, int(port)))
            with socket.create_connection((host, int(port)), timeout=1) as target:
                self.request.sendall(b'HTTP/1.1 200 Connection established\r\n\r\n')
                self.request.sendall(target.recv(128))
        except (OSError, ValueError):
            pass


class DiscoveryTests(unittest.TestCase):
    def fixture(self, mode, ipv6=False):
        cls = type('IPv6Server', (Server,), {'address_family': socket.AF_INET6}) if ipv6 else Server
        server = cls(('::1' if ipv6 else '127.0.0.1', 0), Handler)
        server.mode, server.destinations = mode, []
        thread = threading.Thread(target=lambda: server.serve_forever(poll_interval=.02), daemon=True)
        thread.start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        return server

    def invoke(self, mode, *values):
        return json.loads(subprocess.check_output([str(BINARY), mode, *map(str, values)], timeout=12))

    def test_actual_socks_and_http_connect(self):
        for mode in ('socks', 'http'):
            server = self.fixture(mode)
            self.assertTrue(self.invoke('probe', f'{"socks5" if mode == "socks" else "http"}://127.0.0.1:{server.server_address[1]}'))
            if mode == 'http':
                self.assertTrue(server.destinations)
                self.assertTrue(all(host == '127.0.0.1' for host, _ in server.destinations))

    def test_open_web_port_and_auth_are_not_accepted(self):
        for mode, scheme in [('web', 'http'), ('auth', 'socks5'), ('silent', 'socks5')]:
            server = self.fixture(mode)
            self.assertFalse(self.invoke('probe', f'{scheme}://127.0.0.1:{server.server_address[1]}'))

    def test_discovery_deduplicates_and_excludes_non_proxy(self):
        servers = [self.fixture(mode) for mode in ('socks', 'http', 'web', 'auth', 'silent')]
        ports = [s.server_address[1] for s in servers]
        started = time.monotonic()
        found = self.invoke('discover', *ports, ports[0], 0, 65536, 1.5)
        self.assertEqual(found, [f'socks5://127.0.0.1:{ports[0]}', f'http://127.0.0.1:{ports[1]}'])
        self.assertLess(time.monotonic() - started, 8)

    def test_ipv6_and_input_limits(self):
        try:
            server = self.fixture('socks', ipv6=True)
        except OSError:
            self.skipTest('IPv6 loopback not available')
        self.assertTrue(self.invoke('probe', f'socks5://[::1]:{server.server_address[1]}'))
        self.assertEqual(self.invoke('validate', 'socks5h://localhost:7897'), 'socks5://127.0.0.1:7897')
        for url in ['http://example.com:8080', 'http://127.1.2.3:8080', 'https://127.0.0.1:8080', 'http://127.0.0.1', 'socks5://user:p@127.0.0.1:1080', 'socks5://127.0.0.1:0']:
            self.assertIsNone(self.invoke('validate', url), url)


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--binary', required=True, type=Path)
    args, rest = parser.parse_known_args()
    BINARY = args.binary.resolve()
    unittest.main(argv=['discovery', *rest])
