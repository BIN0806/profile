import AppKit
import Foundation
import UniformTypeIdentifiers

// JSON is read from stdin so local paths and URLs do not appear in the process list.
struct RuntimeItem: Decodable {
  let id, kind, target, layout, reuse: String
  let frames: [String: [Double]]?
  let browser: BrowserData?
  struct BrowserData: Decodable { let urls: [String] }
}
struct RuntimeRequest: Decodable {
  let action: String
  let desktop: Bool
  let space: UInt64?
  let items: [RuntimeItem]
  let browserLayout: [RuntimeItem]?
  let browserFrames: [String: [Int]]?
  let chats: [String: LocalChat]?
  let selection: String?
  let contents: String?
  let bindings: [String: WindowRef]
  let approved: String?
  var allowOnce: Set<String>? = nil
  func allowed(_ item: RuntimeItem) -> Bool {
    approved == item.id
      || (["codex", "note", "workspace"].contains(item.kind)
        && allowOnce?.contains(item.id) == true)
  }
}
struct WindowRef: Codable {
  let pid: Int32
  let number: UInt32
  let started: Double
  let chatID: UUID?
  let chatTitle: String?
}
struct Geometry {
  let displays: [CGRect]
  let key: String
  init(displays: [CGRect]) {
    self.displays = displays
    key = displays.map { "\(Int($0.width))x\(Int($0.height))@\(Int($0.minX)),\(Int($0.minY))" }
      .joined(separator: "|")
  }
  static func current() throws -> Geometry {
    let screens = NSScreen.screens
    guard let first = screens.first else { throw Blocked("No display available.") }
    return Geometry(
      displays: screens.map { screen in
        let visible = screen.visibleFrame
        return CGRect(
          x: visible.minX, y: first.frame.maxY - visible.maxY, width: visible.width,
          height: visible.height)
      })
  }
  func capture(_ rect: CGRect) -> [Double]? {
    guard
      let index = displays.indices.max(by: {
        area(displays[$0].intersection(rect)) < area(displays[$1].intersection(rect))
      })
    else { return nil }
    let d = displays[index]
    guard rect.width >= 80, rect.height >= 50, area(rect.intersection(d)) > 0 else { return nil }
    return [
      Double(index), (rect.minX - d.minX) / d.width, (rect.minY - d.minY) / d.height,
      rect.width / d.width, rect.height / d.height,
    ]
  }
  func area(_ r: CGRect) -> Double { r.isNull ? 0 : r.width * r.height }
  func distance(_ saved: String) -> Double {
    let parts = saved.split(separator: "|")
    var total = Double(abs(parts.count - displays.count)) * 8
    for (index, s) in parts.prefix(displays.count).enumerated() {
      let pair =
        s.split(separator: "@").first?.split(separator: "x").compactMap { Double($0) } ?? []
      guard pair.count == 2 else { return .infinity }
      total += abs(pair[0] / displays[index].width - 1) + abs(pair[1] / displays[index].height - 1)
    }
    return total
  }
  func resolve(_ layout: String, frames: [String: [Double]]) -> CGRect? {
    let presets: [String: [Double]] = [
      "left": [0, 0, 0, 0.5, 1], "right": [0, 0.5, 0, 0.5, 1], "full": [0, 0, 0, 1, 1],
      "topLeft": [0, 0, 0, 0.5, 0.5], "bottomLeft": [0, 0, 0.5, 0.5, 0.5],
      "topRight": [0, 0.5, 0, 0.5, 0.5], "bottomRight": [0, 0.5, 0.5, 0.5, 0.5],
    ]
    let nearest = frames.keys.sorted().min { distance($0) < distance($1) }
    guard let v = frames[key] ?? nearest.flatMap({ frames[$0] }) ?? presets[layout], v.count == 5,
      v.allSatisfy({ $0.isFinite && abs($0) < 100 }), v[0] >= 0, !displays.isEmpty
    else { return nil }
    let d = displays.indices.contains(Int(v[0])) ? displays[Int(v[0])] : displays[0]
    let width = min(d.width, max(160, d.width * v[3]))
    let height = min(d.height, max(100, d.height * v[4]))
    return CGRect(
      x: min(d.maxX - width, max(d.minX, d.minX + d.width * v[1])),
      y: min(d.maxY - height, max(d.minY, d.minY + d.height * v[2])), width: width, height: height
    ).integral
  }
}

func appURL(_ name: String) -> URL? {
  let value = (name as NSString).expandingTildeInPath
  if value.contains("/") {
    let u = URL(fileURLWithPath: value).standardizedFileURL
    return value.hasPrefix("/") && u.pathExtension == "app"
      && Bundle(url: u)?.bundleIdentifier != nil ? u : nil
  }
  if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: value) { return u }
  for parent in [
    "/Applications", "/System/Applications", "/System/Applications/Utilities",
    NSHomeDirectory() + "/Applications",
  ] {
    let u = URL(fileURLWithPath: parent).appendingPathComponent(
      value.hasSuffix(".app") ? value : value + ".app")
    if Bundle(url: u)?.bundleIdentifier != nil { return u }
  }
  return nil
}

func obsidianReference(_ item: RuntimeItem) throws -> URL {
  let note = item.kind == "note"
  let fields = item.target.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
  var vault = ""
  var path = ""
  if item.target.contains("://") {
    guard note, let c = URLComponents(string: item.target), c.scheme == "obsidian", c.host == "open"
    else { throw Blocked("Choose an Obsidian open link.") }
    vault = c.queryItems?.first(where: { $0.name == "vault" })?.value ?? ""
    path = c.queryItems?.first(where: { $0.name == "file" })?.value ?? ""
  } else if fields.count == 2 {
    vault = String(fields[0])
    path = String(fields[1])
  }
  guard !path.isEmpty, !vault.isEmpty, !path.hasPrefix("/"),
    !path.split(separator: "/").contains(".."),
    !vault.contains("/"),
    ![vault, path].contains(where: { $0.rangeOfCharacter(from: .controlCharacters) != nil })
  else { throw Blocked("Enter Vault/Note.md or Vault/Workspace name.") }
  var uri = URLComponents()
  uri.scheme = "obsidian"
  uri.host = note ? "open" : "profile-workspace"
  uri.queryItems = [
    URLQueryItem(name: "vault", value: vault),
    URLQueryItem(name: note ? "file" : "name", value: path),
    URLQueryItem(name: note ? "paneType" : "item", value: note ? "window" : item.id),
  ]
  guard let url = uri.url else { throw Blocked("Invalid Obsidian reference.") }
  return url
}

func resource(_ item: RuntimeItem) throws -> (URL, URL?) {
  switch item.kind {
  case "app":
    guard let app = appURL(item.target) else {
      throw Blocked("Application unavailable. Check its name or path.")
    }
    return (app, nil)
  case "file", "folder":
    let path = (item.target as NSString).expandingTildeInPath
    let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
    var dir: ObjCBool = false
    guard path.hasPrefix("/"), FileManager.default.fileExists(atPath: url.path, isDirectory: &dir),
      dir.boolValue == (item.kind == "folder"),
      dir.boolValue
        ? !NSWorkspace.shared.isFilePackage(atPath: url.path)
        : (!FileManager.default.isExecutableFile(atPath: url.path)
          && ![
            "command", "scpt", "workflow", "terminal", "webloc", "url", "pkg", "dmg", "app", "sh",
            "tool", "shortcut",
          ].contains(url.pathExtension.lowercased())),
      let app = NSWorkspace.shared.urlForApplication(toOpen: url)
    else { throw Blocked("Choose an existing document or folder. Executables are excluded.") }
    return (app, url)
  case "url":
    guard let url = URL(string: item.target),
      ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil, url.user == nil,
      url.password == nil, let app = NSWorkspace.shared.urlForApplication(toOpen: url)
    else { throw Blocked("Invalid web address.") }
    return (app, url)
  case "chrome":
    guard let app = appURL("com.google.Chrome"), let urls = item.browser?.urls, !urls.isEmpty else {
      throw Blocked("Connect Chrome or import a saved list of tabs.")
    }
    return (app, nil)
  case "note", "workspace":
    guard let app = appURL("md.obsidian") else { throw Blocked("Obsidian is unavailable.") }
    return (app, try obsidianReference(item))
  default: throw Blocked("Unsupported item.")
  }
}

func documentMatches(_ window: AXUIElement, _ url: URL?) -> Bool {
  guard let url, url.isFileURL else { return false }
  let raw = idString(window, "AXDocument")
  let actual = raw.hasPrefix("/") ? URL(fileURLWithPath: raw) : URL(string: raw)
  return actual?.isFileURL == true
    && actual?.resolvingSymlinksInPath().standardizedFileURL.path
      == url.resolvingSymlinksInPath().standardizedFileURL.path
}

// Some Finder windows expose no document URL. Only use the folder name to
// corroborate a new window ID or a previously bound process/window pair.
func linkedDocument(_ window: AXUIElement, _ url: URL?, _ folder: Bool) -> Bool {
  if documentMatches(window, url) { return true }
  guard folder, let url, idString(window, "AXDocument").isEmpty else { return false }
  let title = string(window, "AXTitle")
  return title == url.lastPathComponent
    || title == FileManager.default.displayName(atPath: url.path)
}

func nativeWindows(_ app: NSRunningApplication, reader: SpaceReader) -> [CGWindowID: AXUIElement] {
  var result = [CGWindowID: AXUIElement]()
  for w in elements(controls(app), "AXWindows") where string(w, "AXSubrole") == "AXStandardWindow" {
    if let n = try? reader.number(w) { result[n] = w }
  }
  return result
}

func runtime(
  _ log: inout [String: Any], data: Data = FileHandle.standardInput.readDataToEndOfFile(),
  checkAccess: () -> Bool = { AXIsProcessTrusted() },
  openSettings: (URL) -> Bool = { NSWorkspace.shared.open($0) }
) throws {
  guard data.count < 8_000_000,
    let request = try? JSONDecoder().decode(RuntimeRequest.self, from: data),
    [
      "launch", "capture", "status", "inspect", "settings", "choose", "integrations", "export",
      "checkBrowser", "reveal", "display",
    ]
    .contains(request.action),
    request.items.count <= 100
  else { throw Blocked("Invalid helper request.") }
  // The settings shortcut is navigation only. An explicit AX prompt here would
  // open another system alert even when a stale grant already appears enabled.
  if request.action == "settings" {
    guard
      let link = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"),
      openSettings(link)
    else { throw Blocked("Open Privacy & Security, then Accessibility in System Settings.") }
    return
  }
  if request.action == "status" {
    log["accessibility"] = checkAccess()
    return
  }
  if request.action == "reveal" {
    // Resolve the host from the running helper, never by name. Other copies of
    // Profile (including archived builds) may be registered with Launch Services.
    let host = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    guard host.pathExtension == "app", Bundle(url: host)?.bundleIdentifier == "local.profile.workspace"
    else { throw Blocked("Choose the installed Profile.app in your Applications folder.") }
    NSWorkspace.shared.activateFileViewerSelecting([host])
    return
  }
  let controlsWindows = request.action == "launch" || request.action == "capture"
  let trusted = controlsWindows && checkAccess()
  if controlsWindows { log["accessibility"] = trusted }
  let geometry = try Geometry.current()
  log["display"] = geometry.key
  if request.action == "display" { return }
  var bounds = [String: [String: Int]]()
  for item in request.browserLayout ?? [] {
    if let frame = geometry.resolve(item.layout, frames: item.frames ?? [:]) {
      bounds[item.id] = [
        "left": Int(frame.minX), "top": Int(frame.minY), "width": Int(frame.width),
        "height": Int(frame.height),
      ]
    }
  }
  log["bounds"] = bounds
  if request.action == "choose" || request.action == "export" {
    _ = NSApplication.shared.setActivationPolicy(.accessory)
    NSApp.activate(ignoringOtherApps: true)
    if request.action == "export" {
      guard let text = request.contents, text.utf8.count <= 6_000_000 else {
        throw Blocked("Export too large.")
      }
      let dialog = NSSavePanel()
      dialog.nameFieldStringValue = "Profile.json"
      dialog.allowedContentTypes = [.json]
      if dialog.runModal() == .OK, let url = dialog.url {
        guard url.pathExtension.lowercased() == "json" else { throw Blocked("Choose a JSON file.") }
        do { try text.write(to: url, atomically: true, encoding: .utf8) } catch {
          throw Blocked("Unable to save the profile.")
        }
        log["saved"] = true
      }
      return
    }
    let dialog = NSOpenPanel()
    dialog.allowsMultipleSelection = false
    dialog.canChooseDirectories = request.selection == "folder"
    dialog.canChooseFiles = request.selection != "folder"
    dialog.prompt = "Link"
    if request.selection == "app" {
      dialog.allowedContentTypes = [.applicationBundle]
      dialog.directoryURL = URL(fileURLWithPath: "/Applications")
    }
    if dialog.runModal() == .OK, let url = dialog.url { log["selection"] = url.path }
    return
  }
  if request.action == "integrations" {
    let url = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent("Resources/integrations")
    guard FileManager.default.fileExists(atPath: url.path) else {
      throw Blocked("Open the integrations folder beside the project source.")
    }
    NSWorkspace.shared.activateFileViewerSelecting([
      url.appendingPathComponent(request.selection == "chrome" ? "chrome" : "obsidian")
    ])
    return
  }
  if request.action == "inspect" {
    guard let app = try? application(hostID) else { throw Blocked("Codex is not running.") }
    _ = app.activate(options: [])
    return
  }
  let reader: SpaceReader
  do { reader = try SpaceReader() } catch {
    if request.desktop { log["desktopBlocked"] = true }
    throw Blocked("This macOS version does not expose the required window controls.")
  }
  func browserRect(_ key: String) -> CGRect? {
    guard let data = request.browserFrames?[key], data.count == 4,
      data.allSatisfy({ $0 >= -100000 && $0 <= 100000 }), data[2] >= 80, data[3] >= 50
    else { return nil }
    return CGRect(x: data[0], y: data[1], width: data[2], height: data[3])
  }
  if request.action == "checkBrowser" {
    guard let space = request.space, let key = request.browserFrames?.keys.first,
      let rect = browserRect(key),
      let chrome = try? application("com.google.Chrome"), try reader.map().current == space
    else {
      log["matched"] = false
      return
    }
    let same = try reader.existingFrames(owner: chrome.processIdentifier).values.filter {
      !$0.spaces.isEmpty && approximatelyEqual($0.frame, rect)
    }
    log["matched"] = same.count == 1 && same.first?.spaces == [space]
    return
  }
  let capture = request.action == "capture"
  var controller: MissionControl?
  var space: UInt64?
  if request.desktop && !capture {
    guard trusted else {
      log["desktopBlocked"] = true
      throw Blocked("Profile needs Accessibility access to open a separate desktop.")
    }
    do {
      let control = try MissionControl()
      controller = control
      if let previous = request.space {
        guard control.original.regular.contains(previous) else {
          log["missingDesktop"] = true
          throw Blocked("Saved desktop is unavailable.")
        }
        try control.go(previous, returningToSession: true)
        space = previous
      } else {
        let new = try control.create()
        do {
          try control.go(new)
          space = new
          log["createdSpace"] = true
        } catch {
          try? control.restore()
          throw error
        }
      }
      log["space"] = space
    } catch {
      log["desktopBlocked"] = true
      if log["missingDesktop"] as? Bool == true {
        throw Blocked("The previous Space was closed. Retry to create a new one.")
      }
      throw Blocked("Could not verify the requested Space. No fallback was used.")
    }
  }
  // Start the paired browser without passing any of the saved URLs to an
  // unpaired Chrome profile. Only the registered client receives the job.
  if !capture, let linked = request.browserLayout, !linked.isEmpty,
    NSRunningApplication.runningApplications(withBundleIdentifier: "com.google.Chrome").isEmpty,
    let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome")
  {
    let options = NSWorkspace.OpenConfiguration()
    options.activates = false
    options.arguments = ["--no-startup-window"]
    var started = false
    NSWorkspace.shared.openApplication(at: url, configuration: options) { app, _ in
      started = app != nil
    }
    try? waitFor("Chrome is starting.", timeout: 4) { started }
    log["chromeStarted"] = started
  }
  var rows = [[String: Any]]()
  if capture {
    for i in request.browserLayout ?? [] {
      if let rect = browserRect(i.id), let proportions = geometry.capture(rect) {
        rows.append([
          "id": i.id, "frame": proportions, "state": "ready", "message": "Chrome layout captured.",
        ])
      } else {
        rows.append([
          "id": i.id, "state": "skipped", "message": "Waiting for a visible browser window.",
        ])
      }
    }
  }
  var reserved = Set(request.bindings.values.map(\.number))
  for item in request.items where item.kind != "codex" {
    var row: [String: Any] = ["id": item.id, "state": "attention"]
    defer { rows.append(row) }
    do {
      if let target = space, try reader.map().current != target {
        row["message"] = "Destination changed. Retry to return to this profile."
        continue
      }
      let (bundle, url) = try resource(item)
      guard let bundleID = Bundle(url: bundle)?.bundleIdentifier,
        bundleID != "local.profile.workspace"
      else { throw Blocked("Cannot open that application.") }
      if item.kind == "app" && [hostID, "md.obsidian"].contains(bundleID) {
        throw Blocked("Use a dedicated conversation or note reference.")
      }
      let instances = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
      guard instances.count <= 1 else {
        throw Blocked("Multiple instances found. Inspect the application.")
      }
      var app = instances.first
      var prior: [CGWindowID: AXUIElement] = [:]
      if trusted, let running = app { prior = nativeWindows(running, reader: reader) }
      var match: (CGWindowID, AXUIElement)?
      if let known = request.bindings[item.id], let running = app,
        known.pid == running.processIdentifier,
        known.started == (running.launchDate?.timeIntervalSince1970 ?? 0)
      {
        if let w = prior[known.number] {
          if url?.isFileURL == true && !linkedDocument(w, url, item.kind == "folder") {
            throw Blocked(
              "This window no longer shows the linked document. Inspect before retrying.")
          }
          match = (known.number, w)
        } else if let record = try reader.existingFrames(owner: known.pid)[known.number],
          !record.spaces.isEmpty
        {
          throw Blocked("The linked window is on another desktop or hidden. It was left in place.")
        }
      }
      if capture {
        guard let (_, window) = match, let rect = frame(of: window),
          let proportions = geometry.capture(rect),
          attribute(window, "AXMinimized") as Bool? != true,
          attribute(window, "AXFullScreen") as Bool? != true
        else {
          row["state"] = "skipped"
          row["message"] = "No verified visible window."
          continue
        }
        row["frame"] = proportions
        row["state"] = "ready"
        row["message"] = "Layout captured."
        continue
      }
      if ["note", "workspace"].contains(item.kind), match == nil, !request.allowed(item) {
        row["state"] = "permission"
        row["message"] =
          item.kind == "workspace"
          ? "Request a separate workspace from the Profile plugin? Confirm the notes in Obsidian."
          : "Opening a note may change the active vault. Open this note once?"
        continue
      }
      var createdDocument = false
      var initialWindows = Set<CGWindowID>()
      let existing = prior.filter {
        !reserved.contains($0.key)
          && (url?.isFileURL == true ? documentMatches($0.value, url) : item.kind == "app")
      }
      var forceReuse = false
      if match == nil, existing.count == 1, let pair = existing.first, item.kind != "app" {
        forceReuse = true
        match = (pair.key, pair.value)
      }
      if match == nil {
        let baseline =
          try app.map { Set(try reader.existingFrames(owner: $0.processIdentifier).keys) } ?? []
        initialWindows = baseline.union(prior.keys)
        var requested = false
        if let running = app, item.kind == "app" {
          guard trusted else {
            throw Blocked("Profile needs Accessibility access to request a separate window.")
          }
          let new = hostMenu(running).filter {
            ["New Window", "New Finder Window"].contains(string($0, "AXTitle"))
          }
          if new.count == 1, let command = new.first {
            try press(command)
            requested = true
          } else if existing.count == 1, let pair = existing.first {
            match = (pair.key, pair.value)
            forceReuse = true
          } else {
            throw Blocked("No separate window command. Choose or open a window in the app.")
          }
        } else {
          let chrome =
            bundleID == "com.google.Chrome" && (item.kind == "chrome" || item.kind == "url")
          if chrome {
            let targets = item.kind == "chrome" ? item.browser?.urls ?? [] : [item.target]
            guard !targets.isEmpty, targets.count <= 100,
              targets.allSatisfy({ s in
                guard let u = URL(string: s) else { return false }
                return ["http", "https"].contains(u.scheme ?? "") && u.host != nil && u.user == nil
                  && u.password == nil
              }), let executable = Bundle(url: bundle)?.executableURL
            else { throw Blocked("Invalid Chrome snapshot.") }
            let process = Process()
            process.executableURL = executable
            process.arguments = ["--new-window"] + targets
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            do { try process.run() } catch {
              throw Blocked("Chrome could not open the saved tabs.")
            }
          } else {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            var done = false
            var launched: NSRunningApplication?
            let callback: (NSRunningApplication?, Error?) -> Void = { created, _ in
              launched = created
              done = true
            }
            if item.kind == "folder", let url {
              guard NSWorkspace.shared.open(url) else {
                throw Blocked("Finder could not open this folder.")
              }
              launched = try? application(bundleID)
              done = true
            } else if let url {
              NSWorkspace.shared.open(
                [url], withApplicationAt: bundle, configuration: config, completionHandler: callback
              )
            } else {
              NSWorkspace.shared.openApplication(
                at: bundle, configuration: config, completionHandler: callback)
            }
            try waitFor("Application is still starting. Check it before retrying.", timeout: 8) {
              done
            }
            guard let actual = launched, actual.bundleIdentifier == bundleID else {
              throw Blocked("Could not verify the application.")
            }
            app = actual
          }
          requested = true
        }
        if requested {
          guard trusted else {
            throw Blocked("Open requested. Enable Accessibility to verify and arrange this window.")
          }
          try waitFor(
            "Open requested. No separate window could be verified.",
            timeout: item.kind == "workspace" ? 30 : 6
          ) {
            if app == nil { app = try? application(bundleID) }
            guard let running = app else { return false }
            let all = nativeWindows(running, reader: reader)
            let fresh = all.filter {
              prior[$0.key] == nil && !baseline.contains($0.key) && !reserved.contains($0.key)
            }
            let candidates = fresh.filter {
              if item.kind == "workspace" {
                return string($0.value, "AXTitle").contains("[Profile " + item.id + "]")
              }
              return url?.isFileURL != true || documentMatches($0.value, url)
                || (fresh.count == 1
                  && linkedDocument(
                    $0.value, url, item.kind == "folder" && bundleID == "com.apple.finder"))
            }
            if item.kind == "folder" {
              row["folderCheck"] = [
                "new": fresh.count, "exact": all.values.filter { documentMatches($0, url) }.count,
                "newWithDocument": fresh.values.filter { !idString($0, "AXDocument").isEmpty }
                  .count,
              ]
            }
            guard candidates.count == 1, let pair = candidates.first else { return false }
            match = (pair.key, pair.value)
            return true
          }
          pause(0.4)
          createdDocument = url?.isFileURL == true
        }
      }
      guard let (number, window) = match, let running = app,
        try reader.number(window) == number
      else { throw Blocked("Cannot verify this window.") }
      let started = running.launchDate?.timeIntervalSince1970 ?? 0
      if forceReuse {
        if item.reuse == "leave" {
          row["state"] = "left"
          row["message"] = "Existing match left in place."
          continue
        }
        if item.reuse == "ask" && request.approved != item.id {
          row["state"] = "permission"
          row["message"] = "Move the existing matching window to the saved position?"
          continue
        }
      }
      if createdDocument, let target = space, let controller, controller.created == target,
        try reader.membership(number) != [target], documentMatches(window, url)
      {
        _ = try controller.correct(
          number, protected: initialWindows.union(reserved), target: target
        ) {
          try reader.number(window) == number && documentMatches(window, url)
        }
      }
      if let target = space {
        try Checks.verifyPlacement(
          target: target, active: reader.map().current, membership: reader.membership(number))
      }
      reserved.insert(number)
      row["binding"] =
        ["pid": running.processIdentifier, "number": number, "started": started] as [String: Any]
      if attribute(window, "AXFullScreen") as Bool? == true
        || attribute(window, "AXMinimized") as Bool? == true
      {
        throw Blocked("Window minimized or full screen. Restore it before arranging.")
      }
      if let desired = geometry.resolve(item.layout, frames: item.frames ?? [:]) {
        var verified = false
        for _ in 0..<2 {
          if let rect = frame(of: window), approximatelyEqual(rect, desired) {
            verified = true
            break
          }
          guard try reader.number(window) == number else { break }
          _ = position(window, desired)
          pause(0.28)
          if let rect = frame(of: window), approximatelyEqual(rect, desired) {
            verified = true
            break
          }
        }
        guard verified else {
          throw Blocked("Window opened. Size or position could not be confirmed.")
        }
      }
      if let target = space {
        try Checks.verifyPlacement(
          target: target, active: reader.map().current, membership: reader.membership(number))
      }
      row["state"] = "ready"
      row["message"] =
        item.kind == "chrome" ? "Restored a dedicated window from saved URLs." : "Window verified."
    } catch let error as Blocked { row["message"] = error.description } catch {
      row["message"] = "Window unavailable. Inspect the app and retry."
    }
  }
  let chats = request.items.filter { $0.kind == "codex" }
  if !chats.isEmpty {
    rows += resumeChats(chats, request: request, reader: reader, geometry: geometry, space: space)
  }
  if let destination = space, (try? reader.map().current) != destination {
    log["destinationChanged"] = true
  }
  log["rows"] = rows
}
