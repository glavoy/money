#!/bin/sh
# Serves the dashboard at http://localhost:8000 (CSV loading needs HTTP, not
# file://). Responses are marked no-store so a refresh always picks up
# replaced CSVs and code changes.
cd "$(dirname "$0")" && exec python3 - "${PORT:-8000}" <<'PY'
import sys
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer

class NoCache(SimpleHTTPRequestHandler):
    def end_headers(self):
        self.send_header("Cache-Control", "no-store")
        super().end_headers()

port = int(sys.argv[1])
print(f"Money dashboard: http://localhost:{port}")
ThreadingHTTPServer(("127.0.0.1", port), NoCache).serve_forever()
PY
