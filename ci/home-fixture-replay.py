"""Serve captured provider data to the iPhone UI test. Local TLS only."""
from datetime import datetime, timedelta, timezone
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

# Rebase only the replay clock. The app still derives dates from fixture timestamps.
gulf = timezone(timedelta(hours=4))
day_zero = datetime.now(gulf).replace(hour=18, minute=0, second=0, microsecond=0)
for item, offset in zip(details, (0, 6, 0)):
    match = item["match"]
    kickoff = day_zero + timedelta(days=offset)
    match.update(ts=int(kickoff.timestamp()), date=kickoff.isoformat())
    if offset:
        match.update(status={"short":"NS","long":"Not Started"}, goals={"home":None,"away":None})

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
            rows = [item["match"] for item in details if item["match"]["date"][:10] == day]
            body = {"date": day, "fixtures": rows, "stale": False}
        elif url.path.startswith("/api/team/"):
            club = int(url.path.rsplit("/", 1)[1])
            rows = [item["match"] for item in details
                    if club in (item["match"]["home"]["id"], item["match"]["away"]["id"])]
            body = {"next": [row for row in rows if row["status"]["short"] == "NS"], "stale": False}
        elif url.path.startswith("/api/league/"):
            league = int(url.path.rsplit("/", 1)[1])
            rows = [item["match"] for item in details if item["match"]["league"]["id"] == league]
            body = {"next": [row for row in rows if row["status"]["short"] == "NS"],
                    "last": [row for row in rows if row["status"]["short"] != "NS"], "stale": False}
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
