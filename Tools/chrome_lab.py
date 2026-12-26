"""Test real tab/window APIs in a disposable headless Chrome for Testing profile.

Use a loopback sink in place of the native host. Tools/verify_bundle.py exercises
the signed native host separately. Never open the user's normal Chrome profile.
"""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import json
import os
import secrets
import shutil
import subprocess
import tempfile
import threading

ROOT = Path(__file__).resolve().parents[1]
EXT = ROOT / "integrations/chrome"
BIN = "chrome-mac-arm64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing"
CACHE = Path.home() / "Library/Caches/ms-playwright"
EXE = next((d/BIN for d in sorted(CACHE.glob("chromium-*"), reverse=True) if (d/BIN).is_file()), None)


def main():
    if EXE is None:
        raise RuntimeError("Chrome for Testing required")
    token = secrets.token_hex(16)
    done = threading.Event()
    result = {}

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def do_GET(self):
            self.send_response(200)
            self.end_headers()
            self.wfile.write(b"Profile test")

        def do_POST(self):
            if self.path != "/" + token:
                self.send_error(403)
                return
            result.update(json.loads(self.rfile.read(min(int(self.headers["Content-Length"]), 5000))))
            self.send_response(204)
            self.end_headers()
            done.set()

    with tempfile.TemporaryDirectory(prefix="profile-lab.", dir=ROOT/".build") as base, ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        origin = "http://127.0.0.1:" + str(server.server_port)
        lab = Path(base)
        extension = lab / "extension"
        shutil.copytree(EXT, extension)
        manifest = json.loads((extension/"manifest.json").read_text())
        manifest["host_permissions"] = ["http://127.0.0.1/*"]
        manifest["permissions"].remove("nativeMessaging")
        (extension/"manifest.json").write_text(json.dumps(manifest))
        worker = extension / "worker.js"
        body = worker.read_text()
        if not body.rstrip().endswith("void connect();"):
            raise RuntimeError("Review the lab transport before running")
        test = (ROOT/"Tools/chrome_lab.js").read_text()
        worker.write_text(body.rsplit("void connect();",1)[0] + "\n" + test.replace("ORIGIN_HERE",origin).replace("TOKEN_HERE",token))
        threading.Thread(target=server.serve_forever,daemon=True).start()
        with (lab/"browser.log").open("w") as log:
            proc = subprocess.Popen([EXE, "--headless=new", "--user-data-dir="+str(lab/"data"),
                "--disable-extensions-except="+str(extension), "--load-extension="+str(extension),
                "--no-first-run","--use-mock-keychain","--enable-logging=stderr","--disable-default-apps","--disable-background-networking",
                "--disable-sync","--no-default-browser-check","about:blank"],
                env=dict(os.environ, HOME=base), stdout=log, stderr=log)
            try:
                if not done.wait(40):
                    for line in (lab/"browser.log").read_text(errors="ignore").splitlines():
                        if "extension" in line.lower() or "error" in line.lower() or "CONSOLE" in line:
                            print(line[:240])
                    raise RuntimeError("Timed out waiting for the extension")
            finally:
                if proc.poll() is None:
                    proc.terminate()
                    try:
                        proc.wait(timeout=6)
                    except subprocess.TimeoutExpired:
                        proc.kill()
                        proc.wait()
                server.shutdown()
        print(json.dumps(result, sort_keys=True))
        if not result.get("passed"):
            raise RuntimeError("Chrome lab failed")
    print("Removed the isolated Chrome browser and extension data")


if __name__=="__main__":
    main()
