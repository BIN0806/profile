# Profile Beta 0.2 · Historical snapshot

**This commit preserves the original Chrome extension, Obsidian plugin and setup guide.** The desktop source for this beta was unavailable. For a buildable copy of the full project, use [Beta 0.3](https://github.com/BIN0806/profile/tree/beta-0.3).

## Reopen the archived Mac build locally

The original Apple Silicon archive is kept outside Git. If you have the original archive in `Build/`, extract it to a separate folder and quit any other copy of Profile before opening the app. Both copies use the same application data folder. Back up that folder before testing older builds.

```sh
shasum -a 256 Build/Profile-0.2.0-macOS-arm64.zip
ditto -x -k Build/Profile-0.2.0-macOS-arm64.zip Build/beta-0.2
```

Expected SHA-256 digest: `7dae49fc535b897dcfa8c08588a158852e9f8671f1b8bab617e03154e5581b74`

## Original guide

**Resume opens real windows.** Start with a document and a folder on the current desktop. Use **Preview launch** to simulate decisions without changing any windows. The full CS workflow still requires verified native Codex routing.

## First launch

1. Open `Profile.app`. Choose **Create a profile** or **Use CS template**. Enter one reference per window. The CS template uses a separate desktop and 30 days of history.
2. For a Mac application, enter its name, bundle identifier or full .app path. For a document or folder, use an absolute path or a path beginning with `~/`. Web links must use HTTP or HTTPS. Select placement and an existing-window rule for each item. The default asks before moving an existing match.
3. Choose **Save setup**, then **Permissions**. Window discovery and positioning need Accessibility access. If required, enable the locally built app in System Settings → Privacy & Security → Accessibility and recheck. A rebuild can invalidate previous permission. The preview does not change system settings.
4. Choose **Resume**. With a separate desktop enabled, Profile tries to create a Mac Space and remembers it while the app runs. It asks before falling back to your current desktop. Space control uses experimental macOS interfaces and supports one display. If the desktop changes unexpectedly, check the affected app before retrying.
5. Move the verified windows. **Capture layout** saves their current positions to the latest session immediately. Automatic capture waits for two stable samples about six seconds apart. **View window layout** shows the saved arrangement. Closing the Profile window leaves the menu bar controls running. Use the menu to reopen, pause automatic saving or quit.
6. **Saved setup** and **History** let you inspect and restore a revision. Resume after changing a layout. Automatic capture skips changed windows until they are linked again. The baseline stays separate from session changes.

Profile stores paths, URLs, conversation references and geometry in an unencrypted SQLite database under `~/Library/Application Support/local.profile.workspace/profiles.sqlite3`. Keep secrets out of URLs and paths. History expiration starts when a revision is superseded. **Export** includes the baseline, excluding browser pairing, session history and live window IDs. Review the JSON before sharing. **Import profile** opens a draft with new IDs and resets reuse permissions to ask. Review every reference and reconnect local apps before resuming.

## Chrome

- For a one-time snapshot choose **Import tabs JSON** and select a JSON array of web URLs or an object like `{"name":"CS","tabs":["https://example.org/"]}`. The limit is 100 HTTP(S) tabs. Resume requests a dedicated Chrome window. JSON alone does not monitor future tabs.
- For live groups load [integrations/chrome](integrations/chrome) as an unpacked extension in the intended browser profile. In the Profile editor choose **Select from Chrome** → **Connect a browser profile**. Register the extension ID shown in Chrome. Reload the extension and refresh the group picker. Pairing creates a per-user native host manifest at `~/Library/Application Support/Google/Chrome/NativeMessagingHosts/local.profile.tabs.json`. If the app moves, repeat registration.
- The picker requests named groups of web tabs. Choose group-only, dedicated-window or fixed tracking. A separate browser window is used when a live group cannot be safely matched. Closing a window preserves the last snapshot. Ambiguous bulk removals also retain the previous snapshot. When the selected browser is offline, Profile asks before opening its saved URLs in the default Chrome profile. This fallback has no live tracking.
- To disconnect, disable the extension. The local host only accepts the registered extension origin. The picker temporarily stages group URLs in the local database. The signed host and browser worker are tested separately.

## Codex and Obsidian

- Each Codex conversation uses a separate `codex://threads/<UUID>` reference and placement. **Inspect Codex** activates the native app. Profile cannot reliably confirm which native window owns a chat, so it leaves the conversation and any generation untouched. It does not issue a global link, automatically change a conversation or stop a response.
- Use `Vault/Folder/Note.md` or an Obsidian open URI containing vault and file. Confirm the request to open the note in a new window.
- For a named workspace, enable the core Workspaces plugin and save a workspace. Copy [integrations/obsidian](integrations/obsidian) into the vault as `.obsidian/plugins/profile-workspace`, then enable **Profile Workspace**. Add `Vault/Workspace name` to Profile. Confirm the request in Profile and review the file list in Obsidian. The plugin opens Markdown tabs in a separate window. Choose the latest arrangement, saved layout, notes only or cancel. Notes-only recovery leaves the saved layout intact.
- The plugin stores its own latest Markdown layout in its vault plugin data. It skips other plugin views and does not load a vault-wide workspace. Sidebar state, exact pane dimensions, title acknowledgement and compatibility with other plugins need testing. Profile's menu bar pause applies to Profile session updates. Obsidian plugin data is separate.


This Apple Silicon preview is locally signed and has no Apple notarization.
