#!/usr/bin/env python3
"""Simple round-robin HTTP reverse proxy for two PD Proxy endpoints (streaming-safe)."""

import argparse
import http.client
import http.server
import itertools
import threading
import urllib.parse


class RoundRobinProxy(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    upstreams = []
    counter = itertools.count()
    lock = threading.Lock()

    def log_message(self, fmt, *args):
        print("[lb] " + fmt % args, flush=True)

    def _pick_upstream(self):
        with self.lock:
            idx = next(self.counter) % len(self.upstreams)
        return self.upstreams[idx]

    def _proxy(self):
        upstream = self._pick_upstream()
        parsed = urllib.parse.urlsplit(upstream)
        host = parsed.hostname
        port = parsed.port or 80
        path = self.path

        body_len = int(self.headers.get("Content-Length", "0") or "0")
        body = self.rfile.read(body_len) if body_len > 0 else None

        fwd_headers = {}
        for key, value in self.headers.items():
            if key.lower() in ("host", "connection", "proxy-connection", "keep-alive", "transfer-encoding"):
                continue
            fwd_headers[key] = value
        fwd_headers["Host"] = parsed.netloc

        conn = http.client.HTTPConnection(host, port, timeout=3600)
        try:
            conn.request(self.command, path, body=body, headers=fwd_headers)
            resp = conn.getresponse()
            self.send_response(resp.status, resp.reason)
            for key, value in resp.getheaders():
                if key.lower() in ("transfer-encoding", "content-length", "connection", "keep-alive"):
                    continue
                self.send_header(key, value)
            self.send_header("Connection", "close")
            self.end_headers()
            while True:
                chunk = resp.read(4096)
                if not chunk:
                    break
                self.wfile.write(chunk)
                self.wfile.flush()
        except Exception as exc:
            try:
                self.send_error(502, f"upstream error: {exc}")
            except Exception:
                pass
        finally:
            conn.close()
            self.close_connection = True

    do_GET = _proxy
    do_POST = _proxy
    do_PUT = _proxy
    do_DELETE = _proxy


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--host", default="0.0.0.0")
    parser.add_argument("--port", type=int, default=3000)
    parser.add_argument("--upstreams", nargs="+", required=True)
    args = parser.parse_args()

    RoundRobinProxy.upstreams = args.upstreams
    print(f"[lb] listening on {args.host}:{args.port}, upstreams={args.upstreams}", flush=True)
    server = http.server.ThreadingHTTPServer((args.host, args.port), RoundRobinProxy)
    server.serve_forever()


if __name__ == "__main__":
    main()
