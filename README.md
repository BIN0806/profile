# Profile Beta 0.7

[GitHub](https://github.com/BIN0806/profile) · [Beta history](https://github.com/BIN0806/profile/tags) · [Build on macOS](#build-and-verification) · [Windows pilot](WINDOWS.md)

Profile saves a named workspace and resumes it in real windows. **Preview launch** simulates the decisions without opening your apps. The Apple Silicon build requires macOS 13 or later. Keep Profile in your Applications folder so permissions and browser registration refer to a stable path.

**Beta status.** Desktop switching currently requires a single display. The individual app integrations have been tested separately. A combined restore after a Mac reboot and a full Windows build still need verification.

## Appearance and window layout

Under **Appearance**, choose **System**, **Light** or **Dark**. System follows your computer. Profile remembers your choice on this device and leaves it out of exported setups.

The window list and **Window layout** share the same coordinates. Hover over a window or focus its placement with the keyboard to locate it in the preview. Click the placement or press Space to keep the highlight. Select it again to release it. For multiple saved display configurations, use the layout selector to inspect each one. **Adapted** indicates a position derived from another configuration. Actual sizes can vary with the app and available display area.

You can check **Saved setup** or **History** and return to **Latest session** to continue a launch recovery. Saving edits or restoring another revision clears the previous launch result.

Drag any edge in **Window layout** to resize the window. Shared dividers resize adjacent windows together. Hold Shift to adjust only the selected window. For keyboard control, focus an edge and use the arrow keys for 10-point steps. Hold Option for one-point steps. Changes save on release to the selected display in **Latest session** or **Saved setup**. Choose **Place window** to start from a centered frame for an automatic window.

## Set up your first profile

1. Open **Connections** and check **Window control**. Use **Accessibility settings** to allow Profile to identify and arrange windows. Return to Profile and check for **Enabled**. See [Renew Accessibility access](#renew-accessibility-access) if macOS already shows the switch as on.
2. Choose **Use template**. The editable **Study** profile puts a web browser in the upper left, an AI chatbot in the lower left and note-taking software on the right. The editor starts with Chrome, Codex and Obsidian. You can change each window type and reference before saving. The defaults are a separate desktop and 30 days of history.
3. For Chrome, select a live group or choose **Import tabs JSON** and try [the example](Examples/CS-tabs.json). Use your own links if preferred. A group name alone cannot restore tabs.
4. In Codex, open the desired chat, press **⌘⌥L**, paste its link and choose **Check chat link**. To include more chats, use **Add window** once per chat and give each its own placement. Keep the conversations available in the sidebar.
5. Enter a note such as `School/Notes.md` or change the item to **Obsidian workspace** and enter `School/Course`. Workspaces need the plugin below.
6. Choose **Save setup**. Expand **Permissions for the next launch** to approve the indicated items before switching desktops. These choices clear on launch. You can also review individual requests after launch.
7. Choose **Resume**. Let Profile finish before typing or switching applications. Return to Profile for any items that need attention. **Retry** acts on the affected item. If Profile cannot confirm the desktop, choose **Retry desktop**, **Open here once**, or **Cancel**. It never silently chooses the current desktop.
8. Arrange the windows. **Capture layout** saves the current verified positions immediately. Automatic saving waits for two stable samples about six seconds apart. Give recent changes time to settle before closing windows. Use **Window layout** to review the arrangement.

For other workflows, choose **Create a profile**. Pick an installed application, document or folder, or paste an HTTP(S) URL. The default rule asks before moving an existing match. Some apps reuse windows or enforce minimum sizes. Profile reports failed placement for inspection. An unresolved item can be retried without launching the entire set.

## Renew Accessibility access

An old entry can stay enabled in System Settings after an update changes the app’s code signature. macOS checks the running app’s identity. The label and switch alone can be misleading.

1. In **Connections**, choose **Show Profile in Finder** to locate the running copy. Keep the installed app in your Applications folder.
2. Choose **Accessibility settings**. If an older Profile entry is already enabled, select just that row and remove it with **−**. Use **+** to add the running copy of Profile.app and enable it. Authorize the change on your Mac if asked.
3. Return to Profile. **Window control** should say **Enabled**. You can also use **Check again**. If the change has not taken effect, save any edits, quit Profile from the menu bar and reopen the same copy.

This is the [macOS Accessibility permission](https://support.apple.com/guide/mac-help/mh43185/mac). Full Disk Access is unnecessary for window control. Checking the status and opening settings do not request an additional system alert or change the permission.

If macOS still rejects the new copy after you remove and re-add it, an earlier approval may still be tied to an old build. To clear only Profile’s Accessibility decision, run `/usr/bin/tccutil reset Accessibility local.profile.workspace` in Terminal. This removes that permission. Reopen the Accessibility pane and add the installed app again. Profile never runs this reset automatically.

## Resume, save and transfer

- **Return to** revisits a verified Space while it still exists. Profile saves its reference locally across app restarts during the same Mac boot. After reboot it discards transient IDs and rebuilds from saved references. If the Space was closed, retry to create another. Space automation relies on experimental macOS controls and currently requires one display.
- Profiles store window frames by display arrangement. A new arrangement uses the closest saved geometry, adapted to the available screen area. An app may constrain the final size.
- Closing the Profile window leaves the menu bar controls running. Reopen from the menu or Dock. Use the menu to pause automatic saving or quit. Resume once after restarting Profile to revalidate windows and restart tracking.
- **Latest session** can change automatically. **Saved setup** retains the baseline. Use **History** to recover a previous session, then resume. Retention starts when a revision is superseded.
- **Export → Save JSON…** saves the baseline without history, live window IDs or browser pairing. **Import profile** opens an editable draft with fresh IDs and resets reuse rules to ask. Reconnect local references before resuming. Transfer files manually between machines.
- Profile stores references, chat titles for linked windows, browser URLs and positions locally in unencrypted SQLite at `~/Library/Application Support/local.profile.workspace/profiles.sqlite3`. Avoid secrets in URLs or paths. Review exported JSON before sharing. Profile does not save clipboard contents, note bodies or conversations.

## Chrome

For a snapshot, import a JSON array of 1–100 web URLs or an object such as `{"name":"CS","tabs":["https://example.org/"]}`. This opens saved URLs in a dedicated Chrome window without live tracking.

For live groups, use **Connections → Show Chrome extension**. In the intended Chrome profile open `chrome://extensions`, enable Developer mode and load the [chrome folder](integrations/chrome) as an unpacked extension. Keep that folder in place. In the Profile editor choose **Select from Chrome → Connect a browser profile**, paste the extension ID, then **Register extension**. Reload the extension and use **Refresh groups** with a named group open.

Choose **Group only**, **Dedicated window** or **Fixed snapshot**. Profile can recreate a missing group from saved URLs and retains the last snapshot on window closure or ambiguous bulk removal. It recognizes some intentional empty groups. The picker sees open groups. If the selected browser cannot reconnect, Profile asks before using the default browser profile for a one-time snapshot.

Pairing creates `~/Library/Application Support/Google/Chrome/NativeMessagingHosts/local.profile.tabs.json`. Only register Profile’s own extension ID. Disable the extension to disconnect. If you move the app, register the installed path again. Group URLs are briefly staged in the local database during selection.

## Native Codex

Each reference uses `codex://threads/<UUID>`. Profile looks up the linked chat locally, requests a new native window, selects a sidebar row there and checks the copied link against the requested IDs before placing it. Existing chat windows never receive navigation commands. The shortcut requires the native app, its local CLI, English controls, Accessibility and a discoverable sidebar row.

Verification can use an empty clipboard. If plain text is present, Profile asks first and attempts to restore it after verification. It leaves rich clipboard data alone. Avoid copying or changing focus mid-launch. On a mismatch, a hidden chat, or a busy or unverifiable existing window, **Inspect Codex** lets you review the situation. A newly opened window may remain for inspection. Profile never stops a response or sends prompts.

## Obsidian

Individual notes use a vault-relative path with the vault name or an Obsidian open link containing a vault and file. Profile requests a pop-out. Opening a note can activate the target vault.

For a saved workspace, enable Obsidian’s core Workspaces plugin and save a workspace. Use **Connections → Show Obsidian plugin**. Copy the [obsidian folder](integrations/obsidian) into the vault as `.obsidian/plugins/profile-workspace` and enable **Profile Workspace**. On a Mac, **⌘⇧.** toggles hidden files in Finder.

Enter `Vault/Workspace name`. Review the note list in Obsidian. Choose the latest layout, the original saved layout, notes only or cancel. Notes-only recovery preserves the full saved snapshot. Profile Workspace stores Markdown paths, view modes, active tabs and pane layout in the vault’s own plugin data. It leaves the vault’s main window and sidebars in place. Arbitrary plugin views, sidebar recreation and exact scroll positions are outside this preview. The menu bar pause affects Profile’s session updates. The vault plugin saves its own layout independently.

## Build and verification

Run from this directory using Node, Rust, Swift, Python 3 and the macOS developer tools. To build the app, run `npm ci` followed by `bash Tools/package-mac.sh`. Open `Build/Profile.app` or copy it to your Applications folder.

For a full local check, run the following commands.

```sh
npm ci
swift build
swift test
npm run build
npm test
node --test Tools/*.test.mjs
python3 -m unittest discover -s Tools
python3 Tools/smoke.py
bash Tools/package-mac.sh
python3 Tools/verify_bundle.py
```

The packaging script adds the native helper and signs both executables locally. The Apple Silicon build has no Apple notarization. The hidden desktop test uses a temporary SQLite database and reopens the app. The bundle verification uses an isolated home and a synthetic browser connection. The optional `python3 Tools/chrome_lab.py` and `python3 Tools/chrome_native.py --installed` checks require Chrome for Testing cached by Playwright. The second uses the installed app with temporary browser registration. Build the verified ZIP using `python3 Tools/archive-mac.py`.

### Keep the same Mac signing identity across updates

For repeat local builds, use the same code signing certificate for Profile and its helper. The private key stays in Keychain. Set `PROFILE_SIGNING_IDENTITY` to the certificate’s 40-character fingerprint, or save just the fingerprint in `~/Library/Application Support/Profile Build/signing-identity`. The environment value has priority. Keep the machine-specific configuration outside Git. A missing or unusable configured identity stops packaging before the previous bundle is replaced.

With no configuration, the script warns and signs ad hoc for development. [Apple explains why ad hoc signatures change with each build](https://developer.apple.com/documentation/technotes/tn3127-inside-code-signing-requirements). Switching to a persistent identity requires renewing the permission once. A later change of certificate or signing requirements may require another grant. A local certificate is for development on this Mac. Public distribution requires a separate signing and notarization process.

The [Windows pilot](src-tauri/src/windows.rs) uses full paths for local .exe applications. It checks the process before arranging a unique window on the primary work area. It requests permission to continue on the current desktop when virtual desktops are unavailable. The Windows app has not been built or run on Windows.

The [Obsidian restart check](Tools/obsidian_lab.py) uses `/Applications/Obsidian 2.app`, a temporary configuration and test notes. Point `PROFILE_OBSIDIAN_TOOLS` to a separate directory containing `node_modules/obsidian-launcher` version 3.5.0. Run `python3 Tools/obsidian_lab.py`. It starts and closes only its temporary instance twice.

## Switching between betas

Each completed beta has an annotated Git tag pointing to its commit on `main`. [Beta 0.3](https://github.com/BIN0806/profile/tree/beta-0.3) is the first full source snapshot. [Beta 0.2](https://github.com/BIN0806/profile/tree/beta-0.2) preserves the original Chrome extension, Obsidian plugin and guide. Only the original local Mac archive contains the Beta 0.2 desktop app.

To inspect a beta in a separate folder without changing the current checkout, run these commands from the repository.

```sh
git fetch origin --tags
git tag --list 'beta-*' --sort=-version:refname
git worktree add --detach ../profile-beta-0.3 beta-0.3
```

To change the current checkout instead, commit or stash any edits, run `git switch --detach beta-0.3`, then return with `git switch main`. Switching source code leaves the installed app and your local profiles alone. Rebuild to test a different beta. Back up your application data before running an older build against it.

For development, `npm run beta` checks the labels. To start a new iteration, replace `0.x` in `npm run beta -- 0.x` with the next beta number. This updates the package and interface labels locally. Test the build before committing and tagging it. Keep every iteration in beta until the project owner explicitly approves a stable release.

## Build and check the Swift probe

Run from the folder containing `Package.swift`. Use macOS with the Swift 5.9 or newer toolchain and Python 3. The Swift package has no external package dependencies. The deployment target is macOS 13. Live results cover only the Mac version listed in the report.

```sh
swift build
swift test
python3 -m unittest discover -s Tools
.build/debug/profile-probe preflight
```

The automated tests do not switch desktops or start Codex. The default `preflight` command reads the current desktop, display count, Accessibility permission and native window counts. Its success means the inventory was readable. Check the separate `host.accessibility` and `host.running` fields before live tests.

## Live checks

**These commands can change focus, switch desktops and briefly open windows.** Use an isolated Mac session with one display, a normal desktop, English app menus and Mission Control closed. The launching process needs Accessibility access. The probe never requests permission, changes system settings or restarts the Mac. Leave the mouse and keyboard alone during each test.

| Command after `.build/debug/profile-probe` | Behavior |
| --- | --- |
| `inventory` | Count layer-zero window records by Space membership and opacity without logging titles. |
| `dock-check` | Briefly toggle Mission Control to check its controls. |
| `spaces` | Create one temporary Space, launch a pair of owned windows three times, compare their IDs and frames, return and try to remove the empty Space. |
| `codex` | With a running native app and test manifest, request two new windows on the current Space. Only a matching fixture control inside a verified new window can be selected. |
| `combined` | Run the native test on a new temporary Space. Stop on uncertain membership or focus. |
| `correction` | Place a probe-owned window on the wrong desktop, request a move and check its membership twice. |
| `codex-correction` | Test one fresh blank Codex window. If direct placement fails, verify closure before requesting a single replacement on the new Space. |

Each command prints JSON. Exit code 0 indicates that the command’s own checks passed. Exit code 2 means blocked or unverified. Check `blocked`, `cleanupError`, `restoredOriginalDesktopSet` and the window counts before retrying. If a Space cannot be proven safe to remove, the probe leaves it for inspection. An extra record without desktop membership can outlive a closed window. Compare with a later `preflight`.

## Disposable Codex chats

Only the native Codex tests need the `codex` executable on the path. The original helper creates two empty same-title threads over the local app server. The native macOS app handles window tests. No command sends a global deep link.

In a dedicated test account, run the following commands in order. Read each result before continuing.

```sh
python3 Tools/fixtures.py create
python3 Tools/fixtures.py check
.build/debug/profile-probe codex
```

Run `.build/debug/profile-probe combined` separately to inspect the behavior on a new Space. The combined test can stop at desktop placement before checking chat identity. An empty thread may be missing from the sidebar. Both commands require an independently observed thread ID for a passing result.

After the tests, including blocked runs, use `python3 Tools/fixtures.py archive`. It rechecks the fixture IDs, exact title, workspace, empty turns, preview and activity status. It refuses to archive an unverifiable conversation. It does not delete chats. Keep the ignored `.build/fixture-threads.json` manifest until cleanup is complete.

For populated experiments, [lab.py](Tools/lab.py) uses a loopback-only response stub and two random test messages. Each run requires a new private directory such as `mktemp -d "$PWD/.build/profile-lab.XXXXXXXX"`. Pass its full path to `python3 Tools/lab.py create`, then `check`. Set `PROFILE_LAB` to the directory's basename for Swift commands. The historical probes used `codex lab-pair` before testing `codex popout` or `codex lab-pair label-click popout`. These commands can briefly take focus. A nonempty clipboard skips copy-link verification. Only choose pop-out after identifying a test conversation. Finish with `python3 Tools/lab.py archive` and the same path. Verify the archive before removing the disposable directory.

The [current pair check](Tools/ChatPair.swift) is a standalone lab executable. It needs a verified, populated pair from `Tools/lab.py check`, an empty clipboard and explicit permission to take focus. Compile it alongside all Swift sources except main.swift, then run it from this directory with `PROFILE_LAB` set as above. It uses [NativeChats.swift](Sources/ProfileProbe/NativeChats.swift), compares the two exact copied IDs with the fixture messages, checks placement and retries with existing bindings. Verify cleanup and archive the fixtures even after a failed test.

## Implementation limits

- [DesktopMap.swift](Sources/ProfileProbe/DesktopMap.swift) reads session-local Space membership using undocumented macOS symbols. [MissionControl.swift](Sources/ProfileProbe/MissionControl.swift) uses a private toggle and Accessibility controls. The implementation may break with an OS update. Space numbers in logs are only meaningful during their original session.
- The original lab probe [Codex.swift](Sources/ProfileProbe/Codex.swift) matches specific fixture identifiers inside newly observed native windows and requires a unique web area with the expected thread URL for verification. It cannot prove the activity of a background chat. It does not select a window by title or route to whichever app window has focus.
- [Checks.swift](Sources/ProfileProbe/Checks.swift) contains the decisions exercised by the [Swift tests](Tests/ProfileProbeTests/). [Python tests](Tools/test_fixtures.py) use a fake server and a temporary manifest.
- Keep reports local. They include app versions, permission status, desktop identifiers and frame measurements. New builds separate active desktop, window membership, and assigned versus unassigned records. Older runs retain their original field names.
