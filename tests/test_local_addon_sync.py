#!/usr/bin/env python3
"""
WINS Test Suite - local-addon sync (control channel, exit codes)
"""

import os
import socket
import sys
import time
import unittest

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, REPO_ROOT)

from core.local_addon import sync_local_addon


class TestSyncLocalAddon(unittest.TestCase):
    def test_dead_control_port_times_out_fast(self):
        """Regression: connecting to a dead port blocked ~130s (kernel TCP
        timeout) because settimeout only covered the RPC read."""
        # Grab a free port and close it: nothing listens there.
        with socket.socket() as s:
            s.bind(("127.0.0.1", 0))
            dead_port = s.getsockname()[1]
        started = time.monotonic()
        result = sync_local_addon("wins-demo", control_port=dead_port, timeout=120.0)
        elapsed = time.monotonic() - started
        self.assertIn("error", result, result)
        self.assertLess(elapsed, 30.0, f"connect must not block for the kernel TCP timeout (took {elapsed:.1f}s)")

    def test_invalid_control_port_is_rejected_without_connecting(self):
        for bad in (0, None, -1, 70000):
            result = sync_local_addon("wins-demo", control_port=bad)
            self.assertIn("error", result, f"port {bad!r} must be rejected")

    def test_control_token_is_sent_before_the_rpc_request(self):
        """The bridge closes clients whose first line is not the token."""
        received = []
        server = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        server.bind(("127.0.0.1", 0))
        port = server.getsockname()[1]
        server.listen(1)
        try:
            result = sync_local_addon("wins-demo", control_port=port,
                                      control_token="tok-abc", timeout=5.0)
            conn, _ = server.accept()
            with conn:
                conn.settimeout(5)
                buf = b""
                while b"\n" in buf[1:] or not buf:
                    chunk = conn.recv(4096)
                    if not chunk:
                        break
                    buf += chunk
                    if buf.count(b"\n") >= 2:
                        break
                received = buf.split(b"\n")
            # First line must be the token, the second the JSON-RPC request.
            self.assertEqual(received[0].decode(), "tok-abc")
            self.assertIn(b"addon.local.sync", received[1])
            self.assertIn("error", result)  # our fake server never answers
        finally:
            server.close()


if __name__ == "__main__":
    unittest.main()
