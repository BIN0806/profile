"""Run the packaged native host and the Profile worker together in Chrome for Testing.

Only the temporary Chrome user directory and temporary HOME receive host registrations.
The web server serves static local test pages. The job and heartbeat go through Chrome.
"""
import json
import os
import secrets
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import threading
import time
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from chrome_lab import ROOT, EXE, EXT


def wait_for(test, seconds=14):
    start = time.monotonic()
    while time.monotonic() - start < seconds:
        value = test()
        if value:
            return value
        time.sleep(.15)
    raise RuntimeError("Timed out at " + test.__name__)


def run():
    if not EXE:
        raise RuntimeError("Install Chrome for Testing first")
    with tempfile.TemporaryDirectory(dir="/private/tmp", prefix="profile-lab.") as name:
        lab = Path(name)
        profile = lab / "data"
        support = lab / "Library/Application Support"
        database = support / "local.profile.workspace/profiles.sqlite3"
        database.parent.mkdir(parents=True)
        if "--installed" in sys.argv:
            bundle=Path.home()/"Applications/Profile.app"
        else:
            bundle=lab/"Profile.app"
            subprocess.run(["ditto",ROOT/"Build/Profile.app",bundle],check=True)
        subprocess.run(["codesign","--verify","--strict","--deep",bundle],check=True)
        exe = bundle/"Contents/MacOS/profile-desktop"
        extension = lab / "extension"
        shutil.copytree(bundle/"Contents/Resources/integrations/chrome", extension)
        token = secrets.token_hex(16)
        event = threading.Event()
        class Control(BaseHTTPRequestHandler):
            def log_message(self, *args):
                pass

            def do_GET(self):
                if self.path.startswith("/error/"):
                    print("Native disconnect",self.path[7:200])
                if self.path.startswith("/"+token+"/"):
                    key = self.path.split("/")[-1]
                    if len(key)!=32 or any(ch not in "abcdefghijklmnop" for ch in key):
                        self.send_error(400)
                        return
                    settings = {"name":"local.profile.tabs", "description":"Profile test",
                                "type":"stdio","path":str(exe),
                                "allowed_origins":["chrome-extension://"+key+"/"]}
                    for folder in [profile, support/"Google/Chrome",support/"Google/ChromeForTesting",
                                   support/"Chromium"]:
                        hosts = folder / "NativeMessagingHosts"
                        hosts.mkdir(parents=True,exist_ok=True)
                        (hosts/"local.profile.tabs.json").write_text(json.dumps(settings))
                    event.set()
                self.send_response(200)
                self.send_header("Access-Control-Allow-Origin","*")
                self.end_headers()
                self.wfile.write(b"Profile lab")

        server = ThreadingHTTPServer(("127.0.0.1",0),Control)
        origin = "http://127.0.0.1:"+str(server.server_port)
        threading.Thread(target=server.serve_forever,daemon=True).start()
        manifest=extension/"manifest.json"
        config=json.loads(manifest.read_text())
        config["host_permissions"]=["http://127.0.0.1/*"]
        manifest.write_text(json.dumps(config))
        worker=extension/"worker.js"
        code=worker.read_text()
        if not code.rstrip().endswith("void connect();"):
            raise RuntimeError("Review the Chrome startup code first")
        start = "fetch("+json.dumps(origin+"/"+token+"/")+"+chrome.runtime.id).then(()=>connect());"
        code=code.replace("void chrome.runtime.lastError;",'fetch("'+origin+'/error/"+encodeURIComponent(chrome.runtime.lastError?.message||"closed"));')
        start=start.replace(".then(()=>connect());",'.then(async r=>{await r.text();await connect()}).catch(e=>fetch("'+origin+'/error/"+encodeURIComponent(e.message)));')
        worker.write_text(code.rsplit("void connect();",1)[0]+start)
        args = [EXE, "--headless=new", "--user-data-dir="+str(profile),
                "--disable-extensions-except="+str(extension),"--load-extension="+str(extension),
                "--no-first-run","--enable-logging=stderr","--vmodule=native_message*=2,native_process*=2","--use-mock-keychain","--disable-default-apps",
                "--disable-background-networking","--disable-sync","--no-default-browser-check","about:blank"]
        with (lab/"chrome.log").open("w") as out:
            child = subprocess.Popen(args,stdout=out,stderr=out,
                env=dict(os.environ,HOME=name,CFFIXED_USER_HOME=name))
            try:
                if not event.wait(12):
                    raise RuntimeError("Worker startup failed")
                def heartbeat():
                    if database.exists():
                        with sqlite3.connect(database) as db:
                            try:
                                return db.execute("SELECT id FROM browsers LIMIT 1").fetchone()
                            except sqlite3.OperationalError:
                                pass
                client = wait_for(heartbeat,8)[0]
                db=sqlite3.connect(database)
                try:
                    key=str(uuid.uuid4())
                    urls=[origin+"/tab/"+str(i) for i in range(6)]
                    task=dict(name="CS",item=key,urls=urls,tracking="group",
                              bounds=dict(left=35,top=30,width=720,height=560))
                    def launch():
                        job=str(uuid.uuid4())
                        db.execute("INSERT INTO jobs VALUES(?,?,?,?,NULL)",
                                   (job,client,int(time.time())+12,json.dumps(task)))
                        db.commit()
                        def acknowledged():
                            res=db.execute("SELECT reply FROM jobs WHERE id=?",(job,)).fetchone()
                            if res and res[0]=="attention":
                                raise RuntimeError("Browser refused a restore request")
                            return res and res[0]=="ok"
                        wait_for(acknowledged)
                    launch()
                    launch()
                    db.execute("INSERT OR REPLACE INTO picker VALUES(?,?)",(client,int(time.time())+10))
                    db.commit()
                    def group_list():
                        row=db.execute("SELECT groups_json FROM browsers WHERE id=?",(client,)).fetchone()
                        return row and json.loads(row[0])
                    groups=wait_for(group_list)
                    if groups!=[{"name":"CS","urls":urls}]:
                        raise RuntimeError("Unexpected tab list or duplicate group")
                    size=db.execute("SELECT rect FROM browser_frames WHERE browser=? AND item=?",(client,key)).fetchone()
                    if not size or json.loads(size[0])[2:]!=[720,560]:
                        raise RuntimeError("Unexpected window bounds")
                    print("Chrome for Testing + packaged native host passed. Two requests, one group, six tabs in order, 720 × 560.")
                finally:
                    db.close()
            except Exception:
                print("Temp database created",database.exists())
                print("Test host running",str(exe) in subprocess.check_output(["ps","-axo","comm="],text=True))
                for line in (lab/"chrome.log").read_text(errors="ignore").splitlines():
                    if "native" in line.lower() or "console" in line.lower():
                        print(line[:240])
                raise
            finally:
                if child.poll() is None:
                    child.terminate()
                    try:
                        child.wait(timeout=6)
                    except subprocess.TimeoutExpired:
                        child.kill()
                        child.wait()
                server.shutdown()
                server.server_close()
        print("Test browser closed")
    print("Disposable home, extension, browser and host registration removed")


if __name__=="__main__":
    run()
