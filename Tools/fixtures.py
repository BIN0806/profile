"""Make two local test threads with the same title. No model turns or live prompts."""
import json
import os
import select
import shutil
import subprocess
import sys
import time
import uuid
from pathlib import Path

root = Path(__file__).resolve().parents[1]
state = root / ".build" / "fixture-threads.json"
title = "Profile • Phase 0 fixture"


class LocalServer:
    def __init__(self, args=None, cwd=root):
        self.seq = 0
        self.process = subprocess.Popen(
            [shutil.which("codex") or "codex", "app-server", *(args or ["--listen", "stdio://"])],
            cwd=cwd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
            bufsize=0, start_new_session=True)
        self.buffer = b""

    def close(self):
        self.process.stdin.close()
        try:
            self.process.wait(timeout=3)
        except subprocess.TimeoutExpired:
            self.process.terminate()
            self.process.wait(timeout=3)

    def call(self, method, **params):
        self.seq += 1
        request = dict(method=method, params=params, id=self.seq)
        if method == "initialized":
            del request["id"]
        self.process.stdin.write(json.dumps(request).encode() + b"\n")
        if method == "initialized":
            return
        deadline = time.monotonic() + 20
        while time.monotonic() < deadline:
            if b"\n" not in self.buffer:
                timeout = max(0, deadline - time.monotonic())
                if not select.select([self.process.stdout], [], [], timeout)[0]:
                    break
                chunk = os.read(self.process.stdout.fileno(), 65536)
                if not chunk:
                    raise RuntimeError("App server exited while handling " + method)
                self.buffer += chunk
                continue
            line, self.buffer = self.buffer.split(b"\n", 1)
            response = json.loads(line)
            if response.get("id") != self.seq or "method" in response:
                continue
            if "error" in response:
                err = response["error"]
                raise RuntimeError(f"{method} ({err['code']}): {err['message'][:180]}")
            return response["result"]
        raise TimeoutError(method)


def save(data):
    state.parent.mkdir(parents=True, exist_ok=True)
    temp = state.with_suffix(".tmp")
    with os.fdopen(os.open(temp, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "w") as out:
        json.dump(data, out)
    temp.replace(state)


def verify(server, identifier):
    thread = server.call("thread/read", threadId=identifier, includeTurns=True)["thread"]
    if (thread.get("id") != identifier or thread.get("name") != title
            or thread.get("turns") != [] or thread.get("preview") != ""
            or thread.get("cwd") != str(root)
            or thread.get("status", {}).get("type") not in ("idle", "notLoaded")):
        raise RuntimeError("Test chat is active, changed or cannot be verified. Leaving it untouched.")


def main(command, server):
    server.call("initialize", clientInfo={"name": "profile-probe", "version": "0.1.0"})
    server.call("initialized")
    if command == "create":
        if state.exists():
            raise RuntimeError("A fixture manifest already exists. Check it or archive its test threads first.")
        manifest = {"title": title, "entries": []}
        for _ in range(2):
            item = server.call("thread/start", cwd=str(root), sandbox="read-only", ephemeral=False)
            identifier = str(uuid.UUID(item["thread"]["id"]))
            manifest["entries"].append(dict(id=identifier))
            save(manifest)
            server.call("thread/name/set", threadId=identifier, name=title)
    if command not in ("create", "check", "archive"):
        raise ValueError("Expected create, check or archive")
    data = json.loads(state.read_text())
    ids = [str(uuid.UUID(entry["id"])) for entry in data["entries"]]
    if data["title"] != title or len(ids) != 2 or len(set(ids)) != 2:
        raise RuntimeError("Expected a manifest of two distinct disposable chats")
    for identifier in ids:
        verify(server, identifier)
    print("Verified both IDs, title, workspace, inactive state and empty turns")
    if command == "archive":
        for identifier in ids:
            verify(server, identifier)
            server.call("thread/archive", threadId=identifier)
            print("Archived one verified test fixture")
        state.rename(state.with_name("archived-" + str(uuid.uuid4()) + ".json"))


if __name__ == "__main__":
    if len(sys.argv) != 2 or sys.argv[1] not in ("create", "check", "archive"):
        sys.exit("Usage: python3 Tools/fixtures.py create|check|archive")
    connection = LocalServer()
    try:
        main(sys.argv[1], connection)
    finally:
        connection.close()
