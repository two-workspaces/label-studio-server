# Railway wrapper: a plain page on $PORT explaining why Label Studio isn't running, so a bad
# variable, too little memory or an unreachable database shows a reason instead of a crash
# loop. Answers 200 on every path (the healthcheck is /health), so the deploy stays
# green while it is up; /api/* gets the same text as JSON.
# Usage: python3 notice.py FILE   (first line: title, the rest: paragraphs separated by blank lines)
import html
import json
import os
import re
import signal
import socket
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

FILE = sys.argv[1]


def read():
    try:
        with open(FILE, encoding="utf-8") as f:
            text = f.read()
    except OSError:
        text = "Label Studio is starting\n"
    title, _, rest = text.partition("\n")
    paras = [p.strip() for p in re.split(r"\n\s*\n", rest) if p.strip()]
    return title, paras


def page(title, paras):
    body = "\n".join(
        "<p>" + re.sub(r"`([^`]+)`", r"<code>\1</code>", html.escape(p)) + "</p>" for p in paras
    )
    return f"""<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1"><meta http-equiv="refresh" content="30">
<title>{html.escape(title)}</title><style>
body{{font:16px/1.55 system-ui,-apple-system,Segoe UI,sans-serif;max-width:44rem;margin:4rem auto;padding:0 1.25rem;color:#1f2933}}
h1{{font-size:1.45rem;color:#c2410c}}code{{background:#f6efe9;padding:.1rem .3rem;border-radius:4px;font-size:.92em}}
small{{color:#66788a}}</style></head><body><h1>{html.escape(title)}</h1>
{body}
<p><small>Shown by the Railway template's start script. This page reloads every 30 seconds.</small></p>
</body></html>"""


class Handler(BaseHTTPRequestHandler):
    def _send(self):
        title, paras = read()
        if self.path.startswith("/api/"):
            data = json.dumps({"detail": title, "notice": paras}).encode()
            ctype = "application/json"
        else:
            data = page(title, paras).encode()
            ctype = "text/html; charset=utf-8"
        self.send_response(200)
        self.send_header("Content-Type", ctype)
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Connection", "close")
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(data)

    do_GET = do_HEAD = do_POST = do_PUT = do_PATCH = do_DELETE = do_OPTIONS = _send

    def log_message(self, *args):
        pass


class Server(ThreadingHTTPServer):
    address_family = socket.AF_INET6
    daemon_threads = True

    def server_bind(self):
        # [::] with v6only off takes IPv4 too (Railway's edge and healthcheck use IPv4).
        self.socket.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 0)
        super().server_bind()


signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
Server(("::", int(os.environ.get("PORT") or 8080)), Handler).serve_forever()
