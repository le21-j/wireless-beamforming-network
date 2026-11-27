"""Display local Pluto session files. Run with --sessions DIR to follow another recorder."""
import argparse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

DASHBOARD = Path(__file__).resolve().parent
ASSETS = {
    "/": ("sw_monitor.html", "text/html; charset=utf-8"),
    "/monitor.js": ("sw_monitor.js", "text/javascript; charset=utf-8"),
    "/monitor.css": ("sw_monitor.css", "text/css; charset=utf-8"),
}


class Monitor(BaseHTTPRequestHandler):
    def reply(self, body, content_type):
        self.send_response(200)
        self.send_header("Content-Type", content_type)
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        url = urlsplit(self.path)
        if url.path in ASSETS:
            filename, mime = ASSETS[url.path]
            self.reply((DASHBOARD / filename).read_bytes(), mime)
            return
        if url.path != "/api/state":
            self.send_error(404)
            return
        paths = sorted(self.server.sessions.glob("*.json"), reverse=True)
        sessions = {p.stem: p for p in paths}
        selected = parse_qs(url.query).get("session", [""])[0]
        if selected and selected not in sessions:
            self.send_error(404, "Unknown session")
            return
        path = sessions.get(selected) or next(iter(paths), None)
        try:
            run = json.loads(path.read_bytes()) if path else None
        except (OSError, ValueError):
            self.send_error(503, "Session unavailable")
            return
        self.reply(json.dumps({"sessions": list(sessions), "run": run}).encode(), "application/json")

    def log_message(self, *args):
        pass


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", type=int, default=8765)
    parser.add_argument("--sessions", type=Path, default=DASHBOARD.parent / "build/link-monitor/sessions")
    args = parser.parse_args()
    with ThreadingHTTPServer(("127.0.0.1", args.port), Monitor) as server:
        server.sessions = args.sessions.resolve()
        print(f"Pluto monitor at http://127.0.0.1:{server.server_port}/ reading {server.sessions}", flush=True)
        server.serve_forever()
