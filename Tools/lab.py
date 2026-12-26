"""Two distinct one-turn test threads. A loopback stub supplies only constant replies."""
import contextlib
import http.server
import json
import os
import sys
import threading
import time
import uuid
from pathlib import Path

from fixtures import LocalServer, root, title

class Reply(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        if self.path != "/v1/responses":
            self.send_error(404)
            return
        self.rfile.read(int(self.headers.get("content-length", 0)))
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.end_headers()
        token = "resp_" + uuid.uuid4().hex
        for event in (
            dict(type="response.created", response=dict(id=token, status="in_progress")),
            dict(type="response.output_item.done", output_index=0,
                 item=dict(type="message", role="assistant", id="msg_"+uuid.uuid4().hex,
                           content=[dict(type="output_text", text="Fixture ready.")], phase="final_answer")),
            dict(type="response.completed", response=dict(id=token, status="completed")),
        ):
            self.wfile.write(("event: "+event["type"]+"\ndata: "+json.dumps(event)+"\n\n").encode())


def get(server, entry):
    return server.call("thread/read", threadId=entry["id"], includeTurns=True)["thread"]


def checked(thread, entry, folder):
    if (thread["id"] != entry["id"] or thread.get("name") != title or
            thread.get("cwd") != str(folder) or
            thread.get("status", {}).get("type") not in ("idle", "notLoaded") or
            len(thread["turns"]) != 1 or thread["turns"][0]["id"] != entry["turn"]):
        return False
    turn = thread["turns"][0]
    texts = [part["text"] for i in turn["items"] if i["type"] == "userMessage"
             for part in i["content"] if part.get("type") == "text"]
    return texts == [entry["marker"]] and turn["status"] == "completed"


def run(folder, action):
    if folder.parent != root / ".build" or not folder.name.startswith("profile-lab.") or not folder.is_dir():
        raise ValueError("Use a disposable Profile lab directory")
    manifest = folder / "fixture-threads.json"
    with contextlib.ExitStack() as stack:
        args = ["--listen", "stdio://"]
        if action == "create":
            if manifest.exists():
                raise RuntimeError("Already created. Check the existing manifest.")
            stub = http.server.HTTPServer(("127.0.0.1", 0), Reply)
            stack.callback(stub.server_close)
            threading.Thread(target=stub.serve_forever, daemon=True).start()
            stack.callback(stub.shutdown)
            args += ["-c", 'model_providers.profile_lab={name="Profile Lab",base_url="http://127.0.0.1:%d/v1",wire_api="responses",supports_websockets=false}' % stub.server_port]
        client = LocalServer(args, cwd=folder)
        stack.callback(client.close)
        client.call("initialize", clientInfo={"name":"profile-lab", "version":"0.2.0"})
        client.call("initialized")
        if action == "create":
            state = {"title":title, "entries":[]}
            def persist():
                with manifest.open("w") as handle:
                    json.dump(state, handle)
            for _ in range(2):
                item = client.call("thread/start", cwd=str(folder), approvalPolicy="never",
                                   modelProvider="profile_lab", model="profile-lab", sandbox="read-only",
                                   ephemeral=False, config={"web_search":"disabled"})["thread"]
                if item.get("modelProvider") != "profile_lab":
                    raise RuntimeError("Local provider not confirmed")
                entry = dict(id=str(uuid.UUID(item["id"])), marker="Profile test "+uuid.uuid4().hex[:16])
                state["entries"].append(entry)
                persist()
                client.call("thread/name/set",threadId=entry["id"],name=title)
                turn = client.call("turn/start",threadId=entry["id"],
                                   input=[dict(type="text",text=entry["marker"])])["turn"]
                entry["turn"] = turn["id"]
                persist()
                for attempt in range(40):
                    time.sleep(.25)
                    thread = get(client,entry)
                    if checked(thread,entry,folder):
                        break
                else:
                    print("Turn status", [x["status"] for x in thread["turns"]])
                    raise RuntimeError("Fixture did not settle")
        state = json.loads(manifest.read_text())
        entries = state["entries"]
        if len(entries)!=2 or len({item["id"] for item in entries})!=2 or state["title"]!=title:
            raise RuntimeError("Invalid pair")
        for entry in entries:
            if not checked(get(client,entry),entry,folder):
                raise RuntimeError("Fixture changed, leaving untouched")
        if action == "archive":
            for entry in entries:
                if not checked(get(client,entry),entry,folder):
                    raise RuntimeError("Thread changed during cleanup")
                client.call("thread/archive",threadId=entry["id"])
            manifest.rename(folder/"archived.json")
        print(action, "verified 2 disposable chats with one completed turn each")


if __name__ == "__main__":
    os.umask(0o077)
    if len(sys.argv)!=3 or sys.argv[1] not in {"create","check","archive"}:
        sys.exit("Usage: python3 Tools/lab.py create|check|archive .build/profile-lab.XXXXXXXX")
    run(Path(sys.argv[2]).resolve(),sys.argv[1])
