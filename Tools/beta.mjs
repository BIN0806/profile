// npm run beta checks the working tree. Pass the next beta number after -- to update it.
// Only the project’s own fields are edited, leaving dependency versions untouched.
import { readFileSync, writeFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { join } from "node:path";

const root = fileURLToPath(new URL("../", import.meta.url));
const pkg = JSON.parse(readFileSync(join(root, "package.json"), "utf8"));
const current = pkg.version.match(/^(0\.\d+)\.0-beta$/)?.[1];
const next = process.argv[2] ?? current;
if (!current || !/^0\.(0|[1-9]\d*)$/.test(next) || process.argv.length > 3)
  throw new Error("Use a beta number such as 0.4. A stable release requires an explicit change.");

const pending = new Map();
function field(name, pattern, value) {
  const path = join(root, name);
  const text = pending.get(path) ?? readFileSync(path, "utf8");
  const match = pattern.exec(text);
  if (!match || match[2] !== value(current))
    throw new Error(name + " is out of sync. Expected " + value(current));
  const start = match.index + match[1].length;
  pending.set(path, text.slice(0,start) + value(next) + text.slice(start + match[2].length));
}
const semver = n => n + ".0-beta";
const numeric = n => n + ".0";
const label = n => "Profile Beta " + n;
const version = /("version"\s*:\s*")([^"]+)/;
for (const file of ["package.json", "package-lock.json", "src-tauri/tauri.conf.json"])
  field(file, version, semver);
field("package-lock.json", /("packages"\s*:\s*\{\s*""\s*:\s*\{\s*"name"[^,]+,\s*"version"\s*:\s*")([^"]+)/, semver);
for (const file of ["src-tauri/Cargo.toml", "src-tauri/Cargo.lock"])
  field(file, /(name = "profile-desktop"\s+version = ")([^"]+)/, semver);
field("src-tauri/tauri.conf.json", /("title"\s*:\s*")([^"]+)/, label);
field("index.html", /(<title>)([^<]+)/, label);
field("ui/main.tsx", /(const betaLabel = ")([^"]+)/, label);
for (const file of ["README.md", "WINDOWS.md"])
  field(file, /^(# )([^·\n]+?)(?= ·|\n)/, label);
for (const file of ["integrations/chrome/manifest.json", "integrations/obsidian/manifest.json"])
  field(file, version, numeric);
field("integrations/chrome/manifest.json", /("version_name": ")([^"]+)/, n => "Beta " + n);
field("integrations/obsidian/manifest.json", /("description": ")([^·]+?) ·/, n => "Beta " + n);

if (next !== current) {
  for (const [path, contents] of pending) writeFileSync(path, contents);
}
console.log(label(next) + " · package metadata and display labels match");
