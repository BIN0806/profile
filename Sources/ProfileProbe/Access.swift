import AppKit
import ApplicationServices

struct Blocked: Error, CustomStringConvertible {
  let description: String
  init(_ message: String) { description = message }
}

let hostID = "com.openai.codex"
func application(_ id: String) throws -> NSRunningApplication {
  let matches = NSRunningApplication.runningApplications(withBundleIdentifier: id)
  guard matches.count == 1 else { throw Blocked("Expected one running " + id + " application") }
  return matches[0]
}

func attribute<T>(_ el: AXUIElement, _ key: String) -> T? {
  var value: CFTypeRef?
  guard AXUIElementCopyAttributeValue(el, key as CFString, &value) == .success else { return nil }
  return value as? T
}

func elements(_ el: AXUIElement, _ key: String = "AXChildren") -> [AXUIElement] {
  attribute(el, key) ?? []
}

func string(_ el: AXUIElement, _ key: String) -> String {
  attribute(el, key) ?? ""
}

func controls(_ host: NSRunningApplication) -> AXUIElement {
  let el = AXUIElementCreateApplication(host.processIdentifier)
  AXUIElementSetMessagingTimeout(el, 1.5)
  return el
}

func press(_ el: AXUIElement, action: String = "AXPress") throws {
  guard AXUIElementPerformAction(el, action as CFString) == .success else {
    throw Blocked("Accessibility could not perform " + action)
  }
}

func pause(_ interval: TimeInterval) {
  RunLoop.current.run(until: Date(timeIntervalSinceNow: interval))
}

func waitFor(_ reason: String, timeout: TimeInterval = 4, _ check: () throws -> Bool) throws {
  let deadline = ProcessInfo.processInfo.systemUptime + timeout
  repeat {
    if try check() { return }
    pause(0.08)
  } while ProcessInfo.processInfo.systemUptime < deadline
  throw Blocked(reason)
}

func hostMenu(_ host: NSRunningApplication) -> [AXUIElement] {
  let menu: AXUIElement? = attribute(controls(host), "AXMenuBar")
  guard let menu else { return [] }
  // Only the application's fixed commands. Do not inspect recent items or user window titles.
  let allowed = ["File", "View", "Chat", "Conversation", "Thread", "Window", "ChatGPT", "Codex"]
  return elements(menu).filter { allowed.contains(string($0, "AXTitle")) }
    .flatMap { elements($0) }.flatMap { elements($0) }
}

func threadID(_ value: String) -> UUID? {
  guard let url = URLComponents(string: value), url.scheme == "codex", url.host == "threads",
    url.user == nil, url.password == nil, url.port == nil,
    url.query == nil, url.fragment == nil, url.percentEncodedPath == url.path,
    url.path.count == 37, url.path.first == "/"
  else { return nil }
  return UUID(uuidString: String(url.path.dropFirst()))
}

func hostInfo() -> [String: Any] {
  let url = URL(string: "codex://threads/new")!
  var info: [String: Any] = [
    "accessibility": AXIsProcessTrusted(), "screens": NSScreen.screens.count,
    "codexHandler": NSWorkspace.shared.urlForApplication(toOpen: url).flatMap {
      Bundle(url: $0)?.bundleIdentifier
    } ?? "none",
  ]
  guard let host = try? application(hostID) else {
    info["running"] = false
    return info
  }
  info["running"] = true
  info["version"] =
    host.bundleURL.flatMap {
      Bundle(url: $0)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    } ?? "unknown"
  guard AXIsProcessTrusted() else { return info }
  let windows = elements(controls(host), "AXWindows")
  info["windowCount"] = windows.count
  info["windowsWithThreadMetadata"] =
    windows.filter { w in
      ["AXDocument", "AXURL", "AXIdentifier"].contains { threadID(idString(w, $0)) != nil }
    }.count
  let names = [
    "New Window", "Open in New Window", "Open Chat in New Window", "Open Thread in New Window",
    "New Chat", "Copy Chat Link", "Copy Thread Link", "Pop Out Chat", "Pop Out",
    "Move Chat to New Window", "Open in Separate Window",
  ]
  info["menuCommands"] = hostMenu(host).compactMap { item -> String? in
    let value = string(item, "AXTitle")
    return names.contains(value) ? value : nil
  }
  return info
}

func frame(of element: AXUIElement) -> CGRect? {
  guard let p: AXValue = attribute(element, "AXPosition"),
    let s: AXValue = attribute(element, "AXSize")
  else { return nil }
  var point = CGPoint.zero
  var size = CGSize.zero
  guard AXValueGetValue(p, .cgPoint, &point), AXValueGetValue(s, .cgSize, &size) else { return nil }
  return CGRect(origin: point, size: size)
}

struct ProtectedWindow {
  let number: CGWindowID
  let position: CGRect?
  let spaces: Set<UInt64>
  init(_ window: AXUIElement, reader: SpaceReader) throws {
    number = try reader.number(window)
    position = frame(of: window)
    spaces = try reader.membership(number)
  }
  func compare(_ other: ProtectedWindow?) -> String {
    guard let other, other.number == number else { return "missing" }
    guard spaces == other.spaces else { return "desktop changed" }
    guard let a = position, let b = other.position else { return "frame unverified" }
    return approximatelyEqual(a, b) ? "same" : "frame changed"
  }
}
