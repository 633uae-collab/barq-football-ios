"""Serve captured provider data to the iPhone UI test. Local TLS only."""
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import ssl
import sys
from urllib.parse import urlsplit, parse_qs

root = Path("BARQTests/Payloads")
details = [json.loads((root / pattern).read_text()) for pattern in (
    "real-match-1557453.json", "real-match-1559185.json", "replay-1490586-000.json")]
by_id = {item["match"]["id"]: item for item in details}

class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        url = urlsplit(self.path)
        if url.path == "/quota/api/fixtures":
            self.send_response(429)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(b'{"error":"LOCAL_REQUEST_BUDGET"}')
            return
        if url.path == "/api/fixtures":
            day = parse_qs(url.query)["date"][0]
            body = {"date": day, "fixtures": [item["match"] for item in details], "stale": False}
        elif url.path.startswith("/api/match/") and int(url.path.rsplit("/", 1)[1]) in by_id:
            body = by_id[int(url.path.rsplit("/", 1)[1])]
        elif url.path == "/api/feed":
            body = {"tracking": 0, "insights": []}
        elif url.path == "/api/stars":
            body = {"date": datetime.now(timezone.utc).date().isoformat(), "players": []}
        else:
            self.send_error(404)
            return
        data = json.dumps(body).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

server = ThreadingHTTPServer(("127.0.0.1", 8443), Handler)
context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
context.load_cert_chain(*sys.argv[1:3])
server.socket = context.wrap_socket(server.socket, server_side=True)
server.serve_forever()
