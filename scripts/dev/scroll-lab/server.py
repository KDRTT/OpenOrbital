#!/usr/bin/env python3
"""Scroll lab (developer tool): compares how mice scroll.

Serves the test page on http://127.0.0.1:8777, runs the recorder (every scroll event with its device, before Open
Orbital rewrites it) and streams its lines to the page; saves each recording the page sends.

Usage:  scripts/dev/scroll-lab/server.py SESSIONS_DIR [RECORDER_BINARY]
        (without a binary it compiles recorder.swift first)
"""
import json, os, queue, subprocess, sys, threading, time
from http.server import ThreadingHTTPServer, BaseHTTPRequestHandler

HERE = os.path.dirname(os.path.abspath(__file__))
SESSIONS = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else os.path.join(HERE, "sessions"))
os.makedirs(SESSIONS, exist_ok=True)
binary = sys.argv[2] if len(sys.argv) > 2 else os.path.join(SESSIONS, "recorder")
if not os.path.exists(binary):
    subprocess.run(["swiftc", "-O", os.path.join(HERE, "recorder.swift"), "-o", binary], check=True)

clients, lock = [], threading.Lock()

def pump():
    proc = subprocess.Popen([binary], stdout=subprocess.PIPE, text=True, bufsize=1)
    # Everything the recorder sees also goes to a raw log, so free scrolling can be analysed afterwards.
    raw = open(os.path.join(SESSIONS, time.strftime("raw-%Y%m%d-%H%M%S.jsonl")), "a", buffering=1)
    for line in proc.stdout:
        raw.write(line)
        with lock:
            for q in clients: q.put(line.strip())

threading.Thread(target=pump, daemon=True).start()

class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args): pass

    def send(self, code, body, kind="application/json"):
        data = body.encode() if isinstance(body, str) else body
        self.send_response(code)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path in ("/", "/index.html"):
            self.send(200, open(os.path.join(HERE, "index.html"), "rb").read(), "text/html; charset=utf-8")
        elif self.path == "/events":
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.send_header("Cache-Control", "no-cache")
            self.end_headers()
            q = queue.Queue()
            with lock: clients.append(q)
            try:
                while True:
                    try: line = q.get(timeout=10)
                    except queue.Empty: line = None
                    self.wfile.write((f"data: {line}\n\n" if line else ": ping\n\n").encode())
                    self.wfile.flush()
            except (BrokenPipeError, ConnectionResetError):
                pass
            finally:
                with lock: clients.remove(q)
        elif self.path == "/sessions":
            out = []
            for name in sorted(os.listdir(SESSIONS)):
                if name.endswith(".json"):
                    with open(os.path.join(SESSIONS, name)) as f: out.append(json.load(f))
            self.send(200, json.dumps(out))
        else:
            self.send(404, "{}")

    def do_POST(self):
        if self.path != "/save": return self.send(404, "{}")
        body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        session = json.loads(body)
        safe = "".join(c if c.isalnum() or c in "-_" else "-" for c in f"{session.get('pattern', 'free')}-{session['device']}")
        name = f"{time.strftime('%H%M%S')}-{safe}.json"
        with open(os.path.join(SESSIONS, name), "w") as f: json.dump(session, f)
        self.send(200, json.dumps({"saved": name}))

print(f"scroll lab on http://127.0.0.1:8777  (sessions in {SESSIONS})", flush=True)
ThreadingHTTPServer(("127.0.0.1", 8777), Handler).serve_forever()
