"""Query just the two lab IDs on the running server. Missing or stale evidence is unknown."""
import json
from pathlib import Path
import sys
if __package__:
    from .fixtures import LocalServer, root, title
else:
    from fixtures import LocalServer, root, title

def signal(thread, entry, folder):
    if thread.get("id") != entry["id"] or thread.get("cwd") != str(folder) or thread.get("name") != title:
        return "unknown"
    status = thread.get("status")
    value = status.get("type") if isinstance(status, dict) else None
    return value if value in ("active", "idle") else "unknown"


def probe(folder):
    if folder.parent != root / ".build" or not folder.name.startswith("profile-lab."):
        raise ValueError("Expected a test folder")
    manifest = json.loads((folder/"fixture-threads.json").read_text())
    if manifest["title"] != title or len(manifest["entries"]) != 2:
        raise ValueError("Invalid pair")
    server = LocalServer(["proxy"], cwd=folder)
    try:
        server.call("initialize", clientInfo={"name":"profile-lab", "version":"0.2.0"})
        server.call("initialized")
        return [signal(server.call("thread/read", threadId=e["id"], includeTurns=False)["thread"], e, folder)
                for e in manifest["entries"]]
    finally:
        server.close()

if __name__ == "__main__":
    try:
        print(json.dumps(probe(Path(sys.argv[1]).resolve())))
    except (OSError, RuntimeError, KeyError, ValueError):
        print('["unknown","unknown"]')
