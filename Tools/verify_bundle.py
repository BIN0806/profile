"""Exercise the signed app and helper with an isolated native-message registration."""
import json
import os
from pathlib import Path
import sqlite3
import struct
import subprocess
import tempfile
import uuid

ROOT = Path(__file__).resolve().parents[1]
BUNDLE = ROOT / "Build/Profile.app"
BIN = BUNDLE / "Contents/MacOS"


def packet(payload):
    data = json.dumps(payload).encode()
    return struct.pack("=I", len(data)) + data


def verify():
    subprocess.run(["codesign", "--verify", "--strict", "--deep", BUNDLE], check=True)
    with tempfile.TemporaryDirectory(dir=ROOT / ".build", prefix="profile-lab.") as home:
        support = Path(home) / "Library/Application Support"
        profiles = support / "local.profile.workspace"
        profiles.mkdir(parents=True)
        folder = support / "Google/Chrome/NativeMessagingHosts"
        folder.mkdir(parents=True)
        origin = "chrome-extension://" + "a"*32 + "/"
        desktop = (BIN / "profile-desktop").resolve()
        env = dict(os.environ, HOME=home)
        (folder / "local.profile.tabs.json").write_text(json.dumps({
            "path": str(desktop), "name": "local.profile.tabs", "type": "stdio",
            "allowed_origins": [origin]
        }))
        client = str(uuid.uuid4())
        hello = packet(dict(client=client, type="poll"))
        group = dict(name="Example", urls=["https://example.org/"])
        request = packet(dict(client=client, type="groups", groups=[group]))

        def send(caller, data):
            return subprocess.run([desktop, caller], input=data, env=env,
                                  capture_output=True, timeout=8, check=True).stdout

        if send(origin.replace("aaa", "bbb"), hello):
            raise RuntimeError("Unexpected origin was accepted")
        if send(origin, hello + request) != packet({})*2:
            raise RuntimeError("Missing native message acknowledgement")
        db = sqlite3.connect(profiles/"profiles.sqlite3")
        try:
            found = db.execute("SELECT groups_json FROM browsers WHERE id=?", (client,)).fetchone()
            if not found or json.loads(found[0]) != [group]:
                raise RuntimeError("Failed to read the isolated Chrome group")
        finally:
            db.close()
        print("Signed host accepted the paired extension and rejected the other origin")

        item = dict(id=str(uuid.uuid4()), kind="codex",
                    target="codex://threads/" + str(uuid.uuid4()), layout="topLeft", reuse="move")
        args = dict(action="launch", desktop=False, items=[item], bindings={},
                    approved=item["id"], browserLayout=[item])
        proc = subprocess.run([BIN/"profile-helper", "runtime"], env=env, check=True,
                              input=json.dumps(args), text=True, capture_output=True, timeout=8)
        answer = json.loads(proc.stdout)
        if answer["rows"][0]["state"] != "protected" or item["id"] not in answer["bounds"]:
            raise RuntimeError("Unexpected helper decision")
        print("Signed helper computed layout bounds and refused to repurpose unknown Codex window")
    if Path(home).exists():
        raise RuntimeError("Temporary profile still exists")
    print("Temporary registration and database removed")


if __name__ == "__main__":
    verify()
