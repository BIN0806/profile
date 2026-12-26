"""Package the local beta and opt-in integrations and verify the extracted app."""
from pathlib import Path
import json
import plistlib
import shutil
import subprocess
import tempfile
import zipfile

root = Path(__file__).resolve().parents[1]
build = root / "Build"
subprocess.run(["node", root/"Tools/beta.mjs"], check=True)
title = json.loads((root/"src-tauri/tauri.conf.json").read_text())["app"]["windows"][0]["title"]
name = title.replace(" ", "-") + "-macOS-arm64"
info = plistlib.loads((build/"Profile.app/Contents/Info.plist").read_bytes())
if info.get("CFBundleGetInfoString") != title:
    raise RuntimeError("Run bash Tools/package-mac.sh to build the current beta first.")
with tempfile.TemporaryDirectory(prefix="profile-lab.", dir=root/".build") as tmp:
    staging = Path(tmp)
    folder = staging/name
    folder.mkdir()
    subprocess.run(["ditto", build/"Profile.app", folder/"Profile.app"], check=True)
    shutil.copytree(root/"integrations", folder/"integrations", ignore=shutil.ignore_patterns(".DS_Store"))
    shutil.copytree(root/"Examples", folder/"Examples", ignore=shutil.ignore_patterns(".DS_Store"))
    guide = (root/"README.md").read_text().split("## Build and verification")[0]
    guide = "\n".join(line for line in guide.splitlines() if not line.startswith("[GitHub]"))
    (folder/"Getting started.md").write_text(guide+"\n\nThis Apple Silicon beta is locally signed and has no Apple notarization.\n")
    archive = staging/(name+".zip")
    subprocess.run(["ditto","-c","-k","--keepParent",folder,archive],check=True)
    with zipfile.ZipFile(archive) as z:
        if z.testzip() or any(x.endswith((".sqlite3",".log",".DS_Store")) for x in z.namelist()):
            raise RuntimeError("Unexpected archive contents")
    test = staging/"check"
    subprocess.run(["ditto","-x","-k",archive,test],check=True)
    app = test/name/"Profile.app"
    subprocess.run(["codesign","--verify","--deep","--strict",app],check=True)
    for file in ["Profile.app/Contents/MacOS/profile-helper","integrations/chrome/worker.js",
                 "integrations/obsidian/main.js","Examples/CS-tabs.json","Getting started.md"]:
        if not (test/name/file).is_file():
            raise RuntimeError("Missing packaged file")
    archive.replace(build/archive.name)
    print("Verified",build/archive.name)
