# Profile Beta 0.3 · Windows pilot

The Windows adapter is source code for an initial native build. It has only been type-checked in isolation on macOS. The Mac application and its helper do not run on Windows.

## Build a development copy

Use a Windows machine with Node.js, Rust’s MSVC toolchain, the Microsoft C++ build tools, Windows SDK and WebView2. Run these commands from the extracted source directory in PowerShell.

```powershell
npm.cmd ci
npm.cmd run build
npm.cmd test
node --test Tools/integrations.test.mjs
npm.cmd run tauri -- build --no-bundle
.\src-tauri\target\release\profile-desktop.exe
```

The last command starts the executable directly. The Mac packaging script and Swift toolchain are unnecessary on Windows.

## First live checks

1. Create an empty profile using the current desktop. Add a local application by its full drive-letter path ending in `.exe`. Start with a disposable app that opens a single ordinary window and keeps its process alive. Use the left-half placement.
2. Resume and check the frame. Move the window and capture its layout. Relaunch Profile and check the saved setup and latest session independently.
3. Choose **Import profile** with JSON exported from the Mac. Review paths, replace local app references and skip unavailable integration targets. Imported profiles get new IDs and ask before reusing existing matches.
4. Enable a separate desktop and resume. This pilot should ask before continuing on the current desktop. Cancel to confirm that no launch occurs.
5. Test a missing executable and a process that exits after launching another application. Confirm that the pilot reports the failure without moving an unrelated window.

## Scope

The pilot handles local application paths and basic window positioning on the primary work area. It can ask Windows to open a web link, folder or supported document. It cannot reliably position a document handed to another running process. Native Codex routing, Chrome pairing, Obsidian workspace integration, virtual desktop creation, Windows file pickers and multi-display placement remain Mac-only or pending. Mac-specific connection controls may be visible. The core profile editor, storage, history and JSON transfer format are shared.
