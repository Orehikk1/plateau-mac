"""Receives files from the Windows PC over the office LAN.

The Windows side PUTs each file (screenshots, the Eltima .spm, logs) to
http://<mac-ip>:8765/<filename> with the header X-Token. Files land in
~/Documents/SL-SS Mac/windows-session/. Nothing else is served or accepted.

    python3 -I scripts/mac_receiver.py --token <secret>

Prints one line per received file, so it can be watched.
"""
import argparse
import http.server
import os
import re
import sys
import time

OUT = os.path.expanduser("~/Documents/SL-SS Mac/windows-session")
MAX_BYTES = 500 * 1024 * 1024
SAFE = re.compile(r"^[A-Za-z0-9._ -]{1,120}$")
HERE = os.path.dirname(os.path.abspath(__file__))
KIT = {n: os.path.join(HERE, *rel) for n, rel in {
    "win_capture.ps1": ("win_capture.ps1",),
    "win_analyze.py": ("win_analyze.py",),
    "win_send.ps1": ("win_send.ps1",),
    "WINDOWS-SESSION.md": ("..", "WINDOWS-SESSION.md"),
}.items()}


def make_handler(token):
    class Handler(http.server.BaseHTTPRequestHandler):
        def _reply(self, code, text):
            self.send_response(code)
            self.send_header("Content-Type", "text/plain")
            self.end_headers()
            self.wfile.write(text.encode())

        def do_PUT(self):
            if self.headers.get("X-Token") != token:
                return self._reply(403, "bad token")
            name = os.path.basename(self.path.lstrip("/").replace("%20", " "))
            if not SAFE.match(name) or name.startswith("."):
                return self._reply(400, "bad name")
            size = int(self.headers.get("Content-Length", "0"))
            if size <= 0 or size > MAX_BYTES:
                return self._reply(413, "bad size")
            tmp = os.path.join(OUT, "." + name + ".part")
            with open(tmp, "wb") as f:
                left = size
                while left:
                    chunk = self.rfile.read(min(left, 1 << 20))
                    if not chunk:
                        break
                    f.write(chunk)
                    left -= len(chunk)
            if left:
                os.remove(tmp)
                return self._reply(400, "short body")
            os.replace(tmp, os.path.join(OUT, name))
            print(time.strftime("%H:%M:%S"), "RECEIVED", name, size, flush=True)
            self._reply(200, "ok")

        def do_GET(self):
            # Health check, plus read-only download of the Windows kit, so the
            # kit itself never has to be carried over.
            if self.headers.get("X-Token") != token:
                return self._reply(403, "bad token")
            name = self.path.lstrip("/")
            if name.startswith("kit/") and name[4:] in KIT:
                body = open(KIT[name[4:]], "rb").read()
                self.send_response(200)
                self.send_header("Content-Type", "application/octet-stream")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
                print(time.strftime("%H:%M:%S"), "SENT KIT", name[4:], flush=True)
                return
            self._reply(200, "slss receiver ok")

        def log_message(self, *args):
            pass

    return Handler


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--token", required=True)
    ap.add_argument("--port", type=int, default=8765)
    a = ap.parse_args()
    os.makedirs(OUT, exist_ok=True)
    srv = http.server.ThreadingHTTPServer(("0.0.0.0", a.port), make_handler(a.token))
    print(time.strftime("%H:%M:%S"), "LISTENING", a.port, OUT, flush=True)
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        sys.exit(0)


if __name__ == "__main__":
    main()
