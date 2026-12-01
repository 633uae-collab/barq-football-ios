"""Replay one official fixture so both native captures show the same match."""
import json
import ssl
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlsplit, parse_qs
from datetime import datetime, timezone

fixture = {
    "id":1557489, "ts":int(datetime(2026,12,2,20,15,tzinfo=timezone.utc).timestamp()),
    "date":"2026-12-03T00:15:00+04:00", "status":{"short":"NS","long":"Not Started"},
    "home":{"id":55,"name":"Brentford","logo":"https://media.api-sports.io/football/teams/55.png"},
    "away":{"id":42,"name":"Arsenal","logo":"https://media.api-sports.io/football/teams/42.png"},
    "league":{"id":39,"name":"الدوري الإنجليزي","season":2026,"round":"Regular Season - 13","logo":"https://media.api-sports.io/football/leagues/39.png"},
    "venue":"Gtech Community Stadium","goals":{"home":None,"away":None}
}
detail = {"match":fixture,"lineups":[],"statistics":[],"events":[]}
try:
    live = json.loads(Path("qa/live-fixture.json").read_text())
    game = live["match"]
    if (game["id"],game["home"]["id"],game["away"]["id"],game["league"]["id"],game["ts"]) == (1557489,55,42,39,fixture["ts"]) and game["status"]["short"]=="NS":
        detail = live; fixture = game
        print("provider response used", flush=True)
    else:
        print("published fixture replay used", flush=True)
except (OSError,ValueError,KeyError,TypeError):
    print("published fixture replay used", flush=True)

class Replay(BaseHTTPRequestHandler):
    def do_GET(self):
        url = urlsplit(self.path)
        if url.path == "/api/match/1557489": out=detail
        elif url.path.startswith("/api/team/"): out={"next":[fixture],"last":[]}
        elif url.path == "/api/fixtures":
            date=parse_qs(url.query).get("date",[""])[0]
            out={"date":date,"fixtures":[fixture] if date==fixture["date"][:10] else [],"stale":False}
        elif url.path.startswith("/api/league/"): out={"next":[fixture],"last":[]}
        elif url.path.startswith("/api/standings/"): out={"groups":[]}
        elif url.path.startswith("/api/h2h/"): out={"fixtures":[]}
        elif url.path=="/api/feed": out={"tracking":0,"insights":[]}
        elif url.path=="/api/stars": out={"date":fixture["date"][:10],"players":[]}
        else:
            self.send_error(404);return
        data=json.dumps(out).encode()
        self.send_response(200);self.send_header("Content-Type","application/json");self.send_header("Content-Length",str(len(data)));self.end_headers();self.wfile.write(data)
server=ThreadingHTTPServer(("127.0.0.1",8443),Replay)
ctx=ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER);ctx.load_cert_chain(*sys.argv[1:3])
server.socket=ctx.wrap_socket(server.socket,server_side=True);server.serve_forever()
