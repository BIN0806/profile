import AppKit

struct LocalChat: Decodable {
  let id: UUID
  let title: String
  let activity: String
}

enum ChatIdentity {
  static func hasDraft(_ value: String) -> Bool {
    !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }
  static func verified(_ link: String, candidates: [String: LocalChat]) -> String? {
    guard let id = threadID(link) else { return nil }
    let matches = candidates.filter { $0.value.id == id }
    return matches.count == 1 ? matches.first?.key : nil
  }

  static func canSelect(
    window: CGWindowID, original: Set<CGWindowID>, focused: CGWindowID?,
    appActive: Bool, verifiedControl: Bool, hasInput: Bool
  ) -> Bool {
    window > 0 && !original.contains(window) && focused == window && appActive && verifiedControl
      && !hasInput
  }
}

// Only copy from a new, positively identified Profile window. Existing clipboard
// contents are never read without per-attempt permission. Refuse rich or hidden data.
private final class LinkCheck {
  let paste = NSPasteboard.general
  let revision: Int
  let previous: String?
  init(allowText: Bool) throws {
    revision = paste.changeCount
    let types = paste.types ?? []
    if types.isEmpty {
      previous = nil
    } else {
      guard allowText, paste.pasteboardItems?.count == 1,
        types.allSatisfy({ $0 == .string || $0.rawValue == "NSStringPboardType" }),
        let text = paste.string(forType: .string), text.utf8.count <= 1_000_000
      else {
        throw Blocked(
          "Clipboard in use. Allow temporary use of plain text once, or clear it and retry. Rich content is left alone."
        )
      }
      previous = text
    }
    guard paste.changeCount == revision else {
      throw Blocked("Clipboard changed. Retry when ready.")
    }
  }

  func read(host: NSRunningApplication, focused: () throws -> Bool) throws -> String {
    guard paste.changeCount == revision, try focused() else {
      throw Blocked("Focus or clipboard changed before verification.")
    }
    try postChatKey(37, flags: [.maskCommand, .maskAlternate], host: host)
    try waitFor("No chat link was returned. Inspect the new window.", timeout: 2) {
      self.paste.changeCount != self.revision
    }
    pause(0.15)
    let written = paste.changeCount
    guard let s = paste.string(forType: .string), threadID(s) != nil, paste.changeCount == written,
      try focused()
    else { throw Blocked("No trustworthy chat link. The new window was left in place.") }
    // Don't clobber a newer copy from the user while the shortcut was in flight.
    if paste.changeCount == written {
      paste.clearContents()
      if let previous { paste.setString(previous, forType: .string) }
    }
    return s
  }
}

private func postChatKey(_ key: CGKeyCode, flags: CGEventFlags, host: NSRunningApplication) throws {
  guard let down = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: true),
    let up = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: false)
  else { throw Blocked("Keyboard event unavailable.") }
  for event in [down, up] {
    event.flags = flags
    event.postToPid(host.processIdentifier)
  }
}

private func chatElements(_ window: AXUIElement, stopAtWebArea: Bool = false) -> [AXUIElement] {
  var q = [window]
  var cursor = 0
  while cursor < q.count && cursor < 3000 {
    let node = q[cursor]
    cursor += 1
    let role = string(node, "AXRole")
    if role == "AXWebArea" && stopAtWebArea { return [node] }
    if !["AXStaticText", "AXTextArea", "AXTextField"].contains(role) { q += elements(node) }
  }
  return stopAtWebArea ? [] : Array(q.prefix(cursor))
}

private func namedArea(_ window: AXUIElement, _ title: String) -> Bool {
  guard let area = chatElements(window, stopAtWebArea: true).first else { return false }
  let name = string(area, "AXTitle")
  return !title.isEmpty && name.contains(title)
}

private func candidates(_ window: AXUIElement, title: String) -> [(AXUIElement, AXUIElement)] {
  var result = [(AXUIElement, AXUIElement)]()
  for label in chatElements(window)
  where string(label, "AXRole") == "AXStaticText" && string(label, "AXValue") == title {
    var cursor: AXUIElement? = label
    var button: AXUIElement?
    for _ in 0..<10 {
      guard let node = cursor else { break }
      let role = string(node, "AXRole")
      if role == "AXButton" && button == nil { button = node }
      if role == "AXList", let button {
        if string(button, "AXDescription").contains(title)
          && !result.contains(where: { CFEqual($0.1, button) })
        {
          result.append((label, button))
        }
        break
      }
      cursor = attribute(node, "AXParent")
    }
  }
  return result
}

private func launchHost() throws -> NSRunningApplication {
  if let host = try? application(hostID) { return host }
  guard NSRunningApplication.runningApplications(withBundleIdentifier: hostID).isEmpty,
    let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: hostID)
  else { throw Blocked("Open the native Codex app and retry.") }
  var complete = false
  NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) {
    _, _ in complete = true
  }
  try waitFor("Codex is still starting. Retry when ready.", timeout: 12) { complete }
  let host = try application(hostID)
  try waitFor("Codex menu is unavailable.", timeout: 10) {
    hostMenu(host).contains(where: { string($0, "AXTitle") == "New Window" })
  }
  return host
}

private func openFreshChat(
  host: NSRunningApplication, reader: SpaceReader, space: UInt64?, title: String, slot: Int,
  copy: LinkCheck, existing: Set<CGWindowID>, opened: (CGWindowID, AXUIElement) -> Void
) throws -> (CGWindowID, AXUIElement, String) {
  let root = controls(host)
  let initial = try reader.existingFrames(owner: host.processIdentifier)
  let prior = Set(try hostWindows(host, reader: reader).keys).union(initial.keys).union(existing)
  let menu = hostMenu(host).filter { string($0, "AXTitle") == "New Window" }
  guard menu.count == 1, let command = menu.first else {
    throw Blocked("Codex has no unique New Window command.")
  }
  func correctDesktop() throws -> Bool {
    guard let space else { return true }
    return try reader.map().current == space
  }
  guard try correctDesktop() else {
    throw Blocked("Desktop changed. Return to this profile and retry.")
  }
  try press(command)
  var fresh = [CGWindowID: AXUIElement]()
  try waitFor("Codex did not confirm a new window. Check it before retrying.", timeout: 9) {
    fresh = try hostWindows(host, reader: reader).filter {
      !prior.contains($0.key) && string($0.value, "AXSubrole") == "AXStandardWindow"
    }
    return !fresh.isEmpty
  }
  guard fresh.count == 1, let (id, window) = fresh.first else {
    throw Blocked("More than one new window appeared. Inspect Codex.")
  }
  func focused() throws -> Bool {
    guard let front: AXUIElement = attribute(root, "AXFocusedWindow"),
      try reader.number(window) == id,
      try correctDesktop()
    else { return false }
    if let space, try reader.membership(id) != [space] { return false }
    return ChatIdentity.canSelect(
      window: id, original: prior, focused: try reader.number(front),
      appActive: NSWorkspace.shared.frontmostApplication?.processIdentifier
        == host.processIdentifier,
      verifiedControl: true, hasInput: false)
  }
  try waitFor("New Codex window is not focused on the expected desktop.", timeout: 3) {
    try focused()
  }
  opened(id, window)
  var matches = [(AXUIElement, AXUIElement)]()
  try waitFor("The linked chat is absent from the sidebar. Show or pin it, then retry.", timeout: 9)
  {
    guard try focused() else { throw Blocked("Focus changed. No chat selected.") }
    matches = candidates(window, title: title)
    return matches.indices.contains(slot)
  }
  let (label, button) = matches[slot]
  guard let owner: AXUIElement = attribute(button, "AXWindow"), try reader.number(owner) == id,
    try focused()
  else {
    throw Blocked("Chat row ownership changed.")
  }
  try press(button, action: "AXScrollToVisible")
  pause(0.45)
  let blocking = chatElements(window).contains { node in
    let role = string(node, "AXRole")
    if role == "AXTextArea" { return ChatIdentity.hasDraft(string(node, "AXValue")) }
    if ["AXSheet", "AXDialog", "AXMenu"].contains(role) { return true }
    if role == "AXButton" {
      let text = string(node, "AXDescription").lowercased()
      return text == "stop" || text.hasPrefix("stop generating") || text.hasPrefix("stop response")
    }
    return false
  }
  guard !blocking else {
    throw Blocked("An input, response or dialog is active. Inspect the new window.")
  }
  guard let rect = frame(of: label), rect.height > 2, rect.width > 2, try focused(),
    AXUIElementSetAttributeValue(button, "AXFocused" as CFString, kCFBooleanTrue) == .success
  else { throw Blocked("Cannot prove a clear, idle chat selection. Inspect Codex.") }
  pause(0.14)
  guard let focusedNode: AXUIElement = attribute(root, "AXFocusedUIElement"),
    CFEqual(focusedNode, button),
    let parent: AXUIElement = attribute(focusedNode, "AXWindow"), try reader.number(parent) == id,
    string(label, "AXValue") == title, string(focusedNode, "AXRole") == "AXButton",
    string(focusedNode, "AXDescription").contains(title), try focused()
  else { throw Blocked("The chosen chat row lost focus. No navigation was sent.") }
  try postChatKey(49, flags: [], host: host)
  try waitFor("The chat did not finish opening. Inspect Codex before retrying.", timeout: 8) {
    guard try focused() else { throw Blocked("Focus changed. No window was moved.") }
    return namedArea(window, title)
  }
  pause(0.4)
  let link = try copy.read(host: host, focused: focused)
  guard try focused(), namedArea(window, title) else {
    throw Blocked("Chat changed during verification.")
  }
  return (id, window, link)
}

func resumeChats(
  _ items: [RuntimeItem], request: RuntimeRequest, reader: SpaceReader, geometry: Geometry,
  space: UInt64?, opened: (CGWindowID, AXUIElement) -> Void = { _, _ in }
) -> [[String: Any]] {
  let metadata = request.chats ?? [:]
  let capture = request.action == "capture"
  var rows = [String: [String: Any]]()
  var pending = [String: LocalChat]()
  var reserved = Set(request.bindings.values.map(\.number))
  func result(_ key: String, _ state: String, _ message: String) {
    rows[key] = ["id": key, "state": state, "message": message]
  }
  for item in items {
    let known = request.bindings[item.id]
    if known != nil && !AXIsProcessTrusted() {
      result(item.id, capture ? "skipped" : "protected",
        "Accessibility access is required to verify the linked window. Codex was left untouched.")
      continue
    }
    if let known, let host = try? application(hostID), known.pid == host.processIdentifier,
      known.started == (host.launchDate?.timeIntervalSince1970 ?? 0),
      let old = try? reader.existingFrames(owner: known.pid), let info = old[known.number],
      !info.spaces.isEmpty
    {
      let title = known.chatTitle ?? ""
      guard !title.isEmpty, known.chatID == threadID(item.target),
        let window = nativeWindows(host, reader: reader)[known.number],
        namedArea(window, title), space == nil || info.spaces == [space!]
      else {
        result(
          item.id, "protected",
          "The previous window changed or moved. Inspect Codex before relinking.")
        continue
      }
      if capture {
        if let f = frame(of: window), let frame = geometry.capture(f),
          attribute(window, "AXMinimized") as Bool? != true,
          attribute(window, "AXFullScreen") as Bool? != true
        {
          result(item.id, "ready", "Linked Codex frame captured.")
          rows[item.id]?["frame"] = frame
        } else {
          result(item.id, "skipped", "Window not visible.")
        }
      } else {
        result(
          item.id, "ready", "Previously verified window still present. Conversation left unchanged."
        )
      }
      continue
    }
    if capture {
      result(item.id, "skipped", "No linked chat window.")
      continue
    }
    guard let meta = metadata[item.id], meta.id == threadID(item.target), !meta.title.isEmpty else {
      result(item.id, "protected", "No verified local chat title. Check the link and account.")
      continue
    }
    if meta.activity == "active" {
      result(item.id, "protected", "Codex is generating. Leave it running and retry later.")
      continue
    }
    if !AXIsProcessTrusted() {
      result(item.id, "attention", "Enable Accessibility for Profile, then retry.")
      continue
    }
    pending[item.id] = meta
  }
  var attempts = [String: Int]()
  var interrupted = false
  var lastOpened: CGWindowID?
  for item in items {
    guard let proposed = pending[item.id],
      let item = items.first(where: {
        pending[$0.id]?.title == proposed.title && rows[$0.id] == nil
      }), let chat = pending[item.id]
    else { continue }
    if interrupted {
      result(item.id, "protected", "Inspect Codex before opening another chat.")
      continue
    }
    let clipboard: LinkCheck
    do { clipboard = try LinkCheck(allowText: request.allowed(item)) } catch {
      result(item.id, "permission", String(describing: error))
      continue
    }
    do {
      let host = try launchHost()
      if let previous = lastOpened {
        guard let front: AXUIElement = attribute(controls(host), "AXFocusedWindow"),
          try reader.number(front) == previous,
          NSWorkspace.shared.frontmostApplication?.processIdentifier == host.processIdentifier
        else { throw Blocked("Focus changed before the next chat. Inspect Codex.") }
      }
      let slot = attempts[chat.title, default: 0]
      attempts[chat.title] = slot + 1
      let (number, window, link) = try openFreshChat(
        host: host, reader: reader, space: space, title: chat.title, slot: slot, copy: clipboard,
        existing: reserved, opened: opened)
      lastOpened = number
      reserved.insert(number)
      let eligible = pending.filter { $0.value.title == chat.title && rows[$0.key] == nil }
      guard let key = ChatIdentity.verified(link, candidates: eligible),
        let chosen = items.first(where: { $0.id == key }), let selection = pending[key]
      else {
        throw Blocked("The returned ID did not match a pending chat. Inspect the new window.")
      }
      let binding: [String: Any] = [
        "number": number, "pid": host.processIdentifier,
        "started": host.launchDate?.timeIntervalSince1970 ?? 0, "chatID": selection.id.uuidString,
        "chatTitle": chat.title,
      ]
      result(key, "ready", "Verified the exact native conversation.")
      rows[key]?["binding"] = binding
      rows[key]?["verifiedChat"] = true
      guard let desired = geometry.resolve(chosen.layout, frames: chosen.frames ?? [:]) else {
        continue
      }
      var placed = false
      for _ in 0..<2 {
        guard try reader.number(window) == number, namedArea(window, chat.title) else { break }
        if let space {
          try Checks.verifyPlacement(
            target: space, active: reader.map().current, membership: reader.membership(number))
        }
        _ = position(window, desired)
        pause(0.4)
        if let frame = frame(of: window), approximatelyEqual(frame, desired) {
          placed = true
          break
        }
      }
      if !placed {
        rows[key]?["state"] = "attention"
        rows[key]?["message"] = "Chat ID confirmed. Codex could not fit the requested frame."
      }
    } catch {
      interrupted = true
      if rows[item.id] == nil { result(item.id, "protected", String(describing: error)) }
    }
  }
  return items.map {
    rows[$0.id] ?? [
      "id": $0.id, "state": "protected",
      "message": "No separate window was confirmed. Inspect Codex.",
    ]
  }
}
