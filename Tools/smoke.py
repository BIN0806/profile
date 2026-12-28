"""Run the hidden Tauri UI twice using the same disposable SQLite database."""
import os
from pathlib import Path
import sqlite3
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]

def main():
    (ROOT / ".build").mkdir(exist_ok=True)
    subprocess.run(["npm", "run", "build"], cwd=ROOT, check=True)
    subprocess.run(["cargo", "build", "--features", "smoke", "--locked", "--manifest-path",
                    "src-tauri/Cargo.toml", "-j", "3"], cwd=ROOT, check=True)
    binary = ROOT / "src-tauri" / "target" / "debug" / "profile-desktop"
    with tempfile.TemporaryDirectory(prefix="profile-lab.", dir=ROOT / ".build") as test:
        for stage in ("save, update, restore and preview", "reopen from disk"):
            result = subprocess.run([binary], env=dict(os.environ, PROFILE_TEST_DIR=test),
                                    stdout=subprocess.PIPE, text=True, timeout=30)
            if result.returncode or "Smoke test true at " + stage not in result.stdout:
                raise RuntimeError("Failed at " + stage + " " + result.stdout[-200:])
            print(result.stdout.strip())
        db = sqlite3.connect(Path(test) / "app-test" / "profiles.sqlite3")
        try:
            if db.execute("PRAGMA integrity_check").fetchone()[0] != "ok":
                raise RuntimeError("Integrity check failed")
            history = db.execute("SELECT source FROM sessions ORDER BY revision").fetchall()
            if history != [("setup",), ("session",), ("session",), ("restore",)]:
                raise RuntimeError("Unexpected session history")
        finally:
            db.close()
        print("Verified database integrity and all four revisions")

if __name__ == "__main__":
    main()
