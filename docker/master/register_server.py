#!/usr/bin/env python3
import os
import threading
from flask import Flask, request, jsonify
from werkzeug.serving import make_server

HOSTS_FILE = os.environ.get("HOSTS_FILE", "/app/hosts.txt")
LOCK = threading.Lock()

app = Flask(__name__)

@app.post("/register")
def register():
    data = request.get_json(silent=True) or {}
    host = (data.get("host") or "").strip()
    user = (data.get("user") or "syncuser").strip()
    port = str(data.get("port") or 22)
    if not host:
        return jsonify({"ok": False, "error": "host required"}), 400

    # Only hostname is stored in hosts.txt; user/port are configured globally or via env.
    os.makedirs(os.path.dirname(HOSTS_FILE), exist_ok=True)
    with LOCK:
        existing = set()
        if os.path.exists(HOSTS_FILE):
            with open(HOSTS_FILE, "r") as f:
                existing = {line.strip() for line in f if line.strip() and not line.startswith("#")}
        if host not in existing:
            with open(HOSTS_FILE, "a") as f:
                f.write(f"{host}\n")
    return jsonify({"ok": True, "host": host})

@app.get("/healthz")
def health():
    return jsonify({"ok": True})

if __name__ == "__main__":
    app.run(host="0.0.0.0", port=8080)
