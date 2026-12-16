#!/usr/bin/env python3
"""Probe only the compiled preview's private, disposable loopback server."""
import base64
import json
import os
from pathlib import Path
import re
import secrets
import selectors
import subprocess
import sys
import tempfile
from time import monotonic
from urllib.error import HTTPError
from urllib.request import Request, urlopen


def listening(process):
    pattern = re.compile(rb"server listening on (http://127\.0\.0\.1:\d+)")
    deadline = monotonic() + 90
    tail = b""
    with selectors.DefaultSelector() as selector:
        selector.register(process.stdout, selectors.EVENT_READ)
        while (remaining := deadline - monotonic()) > 0 and selector.select(remaining):
            chunk = os.read(process.stdout.fileno(), 4096)
            if not chunk:
                break
            tail = (tail + chunk)[-8192:]
            if match := pattern.search(tail):
                return match.group(1).decode()
    raise RuntimeError("The preview did not start on its requested loopback address")


def smoke(binary):
    with tempfile.TemporaryDirectory(prefix="opencode-compaction-smoke-") as scratch:
        root = Path(scratch)
        project = root / "project"
        project.mkdir()
        (root / "home").mkdir()
        password = secrets.token_urlsafe(32)
        env = {
            "PATH": os.environ.get("PATH", os.defpath),
            "HOME": str(root / "home"),
            "XDG_CONFIG_HOME": str(root / "config"),
            "XDG_DATA_HOME": str(root / "data"),
            "XDG_CACHE_HOME": str(root / "cache"),
            "XDG_STATE_HOME": str(root / "state"),
            "OPENCODE_CONFIG_DIR": str(root / "config" / "opencode"),
            "OPENCODE_PASSWORD": password,
            "OPENCODE_DISABLE_MODELS_FETCH": "1",
            "OPENCODE_DISABLE_FILEWATCHER": "1",
            "OPENCODE_CONFIG_PROJECT_DISABLE": "1",
        }
        with subprocess.Popen(
            [binary, "serve", "--hostname", "127.0.0.1", "--port", "0"],
            cwd=project, env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
        ) as process:
            try:
                origin = listening(process)
                auth = base64.b64encode(f"opencode:{password}".encode()).decode()

                def call(path, payload=None):
                    body = None if payload is None else json.dumps(payload).encode()
                    req = Request(origin + path, body, {
                        "Authorization": "Basic " + auth, "Content-Type": "application/json",
                    })
                    try:
                        with urlopen(req, timeout=12) as response:
                            return response.status, json.load(response)
                    except HTTPError as response:
                        with response:
                            return response.code, json.load(response)

                status, info = call("/api/info")
                if status != 200 or info.get("version") != "2.1.1" or info.get("pid") != process.pid:
                    raise RuntimeError("The listening process is not the launched v2.1.1 preview")
                status, created = call("/api/session", {"title": "Isolated compaction smoke", "location": {"directory": str(project)}})
                if status != 200:
                    raise RuntimeError(f"Cannot create an isolated session: HTTP {status}")
                path = "/api/session/" + created["data"]["id"] + "/compaction"
                if call(path) != (200, {"data": {"version": 1, "maxRetainTurns": 100}}):
                    raise RuntimeError("The preview does not advertise exact compaction v1")
                status, failure = call(path, {"id": "msg_empty_smoke", "retain": {"mode": "turn", "turns": 0}})
                if status != 400 or failure.get("kind") != "nothing_to_compact":
                    raise RuntimeError("The preview accepted compaction without an earlier turn")
                print("OpenCode v2.1.1: isolated CLI boot, exact-compaction negotiation and no-history check passed")
            finally:
                if process.poll() is None:
                    process.terminate()
                    try:
                        process.wait(timeout=8)
                    except subprocess.TimeoutExpired:
                        process.kill()


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("Usage: smoke_opencode_compaction.py PREVIEW_EXECUTABLE")
    smoke(str(Path(sys.argv[1]).resolve(strict=True)))
