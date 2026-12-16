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

# Exercise several complete calendar days with provider-captured fixtures, including
# a day with more than one competition. Only their replay clock changes.
calendar_rows = [item["match"] for item in details]
for index, row in enumerate(json.loads((root / "real-team-40.json").read_text())["next"]):
    kickoff = day_zero + timedelta(days=1 if index < 3 else 2, minutes=index * 15)
    row.update(ts=int(kickoff.timestamp()), date=kickoff.isoformat())
    calendar_rows.append(row)

class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        url = urlsplit(self.path)
        if url.path.startswith("/review/api/match/") and url.path.rsplit("/", 1)[-1].isdigit():
            captures = {"1490586": "replay-1490586-022", "1559185": "real-match-1559185",
                        "1557453": "real-match-1557453", "1647438": "replay-1647438-017"}
            capture = captures.get(url.path.rsplit("/", 1)[-1])
            if not capture:
                self.send_error(404)
                return
            body = json.loads((root / (capture + ".json")).read_text())
            # Historical provider response, played back with the current receipt time.
            body["fetchedAt"] = datetime.now(timezone.utc).timestamp() * 1000
        elif url.path == "/review/api/search" and parse_qs(url.query).get("q",[""])[0].lower() == "havertz":
            archive = json.loads((root / "real-profile-review.json").read_text())
            body = {"q":"Havertz","players":[archive["profile"]["player"]],"teams":[],"leagues":[],"matches":[]}
        elif url.path in ("/review/api/player/4000362150", "/review/api/player/4000362150/portrait"):
            archive = json.loads((root / "real-player-362150-review.json").read_text())
            body = archive["portrait" if url.path.endswith("/portrait") else "profile"]
        elif url.path.startswith("/review/api/player/4000231182"):
            archive = json.loads((root / "real-profile-review.json").read_text())
            section = url.path.rsplit("/",1)[-1]
            if section == "4000231182":
                body = archive["profile"]
            elif section in archive:
                body = dict(archive[section], playerId=4000231182)
            else:
                self.send_error(404)
                return
        elif url.path == "/quota/api/fixtures":
            self.send_response(429)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(b'{"error":"LOCAL_REQUEST_BUDGET"}')
            return
        elif url.path == "/story/api/match/1557453":
            # Keep the captured teams and lineups. Move only the fixture clock/state
            # to the next UAE 00:15 so the midnight label and final-day timer are exercised.
            now = datetime.now(gulf)
            kickoff = now.replace(hour=0, minute=15, second=0, microsecond=0)
            if kickoff <= now:
                kickoff += timedelta(days=1)
            body = dict(by_id[1557453])
            body.update(events=[], statistics=[], match=dict(body["match"], ts=int(kickoff.timestamp()),
                date=kickoff.isoformat(), status={"short": "NS"}, goals={"home": None, "away": None}))
        elif url.path.startswith(("/story/api/player/", "/review/api/player/")) and not url.path.endswith("/recent"):
            profiles = json.loads((root / "match-linked-players.json").read_text())
            body = profiles.get(url.path.rsplit("/", 1)[-1])
            if not body:
                self.send_error(404)
                return
        elif url.path.startswith("/story/api/match-leaders/"):
            team_id = url.path.rsplit("/", 1)[-1]
            # Captured responses from the beta service for the two clubs in this replay.
            leaders = json.loads((root / "real-match-leaders-1557453.json").read_text())
            query = parse_qs(url.query)
            body = leaders.get(team_id)
            if (not body or query.get("league") != [str(body["league"])]
                    or query.get("season") != [str(body["season"])]):
                self.send_error(404)
                return
        elif url.path.startswith("/review/api/player/") and url.path.endswith("/recent"):
            body = {"matches": []}
        elif url.path.endswith("/votes"):
            body = {"counts": {"home": 0, "draw": 0, "away": 0}, "sessionOnly": False}
        elif url.path.startswith("/story/api/h2h/"):
            body = {"fixtures": []}
        elif url.path.startswith("/story/api/standings/"):
            body = {"groups": []}
        elif url.path.startswith("/story/api/team/"):
            body = {"transfers": []}
        elif url.path == "/api/fixtures":
            day = parse_qs(url.query)["date"][0]
            rows = [row for row in calendar_rows if row["date"][:10] == day]
            body = {"date": day, "fixtures": rows, "stale": False}
        elif url.path.startswith("/api/team/"):
            club = int(url.path.rsplit("/", 1)[1])
            rows = [row for row in calendar_rows if club in (row["home"]["id"], row["away"]["id"])]
            body = {"next": [row for row in rows if row["status"]["short"] == "NS"], "stale": False}
        elif url.path.startswith("/api/league/"):
            league = int(url.path.rsplit("/", 1)[1])
            rows = [row for row in calendar_rows if row["league"]["id"] == league]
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

class ReplayServer(ThreadingHTTPServer):
    request_queue_size = 128
    daemon_threads = True
    def get_request(self):
        # A preconnected simulator socket must not block the accept loop while
        # another session is waiting to send its TLS ClientHello.
        sock, address = super().get_request()
        sock.settimeout(30)
        return context.wrap_socket(sock, server_side=True, do_handshake_on_connect=False), address

context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
context.load_cert_chain(*sys.argv[1:3])
server = ReplayServer(("127.0.0.1", 8443), Handler)
server.serve_forever()
