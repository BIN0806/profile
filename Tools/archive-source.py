"""Produce a portable source package without build products, local data or runtime logs."""
from pathlib import Path
from tempfile import TemporaryDirectory
from zipfile import ZipFile, ZIP_DEFLATED
import json
import subprocess

root = Path(__file__).resolve().parents[1]
subprocess.run(["node", root / "Tools/beta.mjs"], check=True)
title = json.loads((root / "src-tauri/tauri.conf.json").read_text())["app"]["windows"][0]["title"]
base = title.replace(" ", "-") + "-source"
files = [
    ".gitignore", "AGENTS.md", "WINDOWS.md", "Package.swift", "package.json", "package-lock.json",
    "tsconfig.json", "index.html", "public/appearance.js", "DESIGN.md", ".design/design-preferences.json",
    "src-tauri/build.rs", "src-tauri/tauri.conf.json",
    "src-tauri/Cargo.toml", "src-tauri/Cargo.lock", "src-tauri/smoke.js"
]
extensions = {
    ".swift", ".rs", ".ico", ".icns", ".png", ".ts", ".tsx", ".svg", ".css",
    ".py", ".sh", ".mjs", ".js", ".json"
}
for folder in ["Sources", "Tests", "Tools", "integrations", "Examples", "ui",
               "src-tauri/icons", "src-tauri/src"]:
    for f in sorted((root / folder).rglob("*")):
        if f.is_file() and f.suffix in extensions and not f.is_symlink():
            files.append(f.relative_to(root).as_posix())
readme = (root / "README.md").read_text()
build = root / "Build"
build.mkdir(exist_ok=True)
with TemporaryDirectory(dir=build, prefix="source-") as tmp:
    path = Path(tmp) / (base + ".zip")
    with ZipFile(path, "w", compression=ZIP_DEFLATED) as output:
        for name in files:
            output.write(root / name, base + "/" + name)
        output.writestr(base + "/README.md", readme)
    with ZipFile(path) as source:
        if source.testzip() or len(source.namelist()) != len(set(files)) + 1:
            raise RuntimeError("Source archive integrity check failed")
        for name in files:
            if source.read(base + "/" + name) != (root / name).read_bytes():
                raise RuntimeError("Unexpected content in " + name)
    path.replace(build / path.name)
    print("Verified", len(files) + 1, "source files in", path.name)
