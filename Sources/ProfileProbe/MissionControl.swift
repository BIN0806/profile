import AppKit

/// This adapter supports one display only. Mission Control AX identifiers and
/// the read-only Space map are experimental and must agree before every action.
final class MissionControl {
  let reader: SpaceReader
  private let dock: AXUIElement
  private let manager: AXUIElement?
  private(set) var created: UInt64?
  private(set) var original: DesktopMap

  init() throws {
    guard AXIsProcessTrusted() else { throw Blocked("Accessibility required. No UI changes made.") }
    reader = try SpaceReader()
    original = try reader.map()
    manager = (try? application("com.apple.WindowManager")).map(controls)
    dock = controls(try application("com.apple.dock"))
    guard original.regular.contains(original.current) else {
      throw Blocked("Start on a normal desktop with Mission Control closed.")
    }
  }

  private var group: AXUIElement? {
    // On macOS 27, mc.display is a direct child of WindowManager.
    if let manager,
      elements(manager).contains(where: { string($0, "AXIdentifier") == "mc.display" })
    {
      return manager
    }
    return elements(dock).first { string($0, "AXIdentifier") == "mc" && !elements($0).isEmpty }
  }
  func diagnostics(_ log: inout [String: Any]) throws {
    log["managerFound"] = manager != nil
    log["sessionActive"] =
      (CGSessionCopyCurrentDictionary() as? [String: Any])?["kCGSSessionOnConsoleKey"] as? Bool
      ?? false
    log["wasOpen"] = group != nil
    guard group == nil else { throw Blocked("Mission Control already open") }
    try toggle()
    pause(1)
    if let group {
      log["hasAddButton"] = item("mc.spaces.add") != nil
      log["listSize"] = item("mc.spaces.list").map { elements($0).count } ?? -1
      log["manager"] = manager.map { CFEqual(group, $0) } ?? false
    }
    if group != nil {
      try toggle()
      pause(0.65)
    }
    log["dockControlVisibleAtEnd"] = group != nil
  }

  private func toggle() throws {
    // Same toggle as hs.spaces.toggleMissionControl. Never use coordinate clicks.
    typealias Notify = @convention(c) (CFString, Int32) -> Int32
    let notify = try SpaceReader.resolve(["CoreDockSendNotification"], as: Notify.self)
    _ = notify("com.apple.expose.awake" as CFString, 0)
  }

  private func item(_ identifier: String) -> AXUIElement? {
    guard var node = group else { return nil }
    for id in ["mc.display", "mc.spaces", identifier] {
      let matches = elements(node).filter { string($0, "AXIdentifier") == id }
      guard matches.count == 1 else { return nil }
      node = matches[0]
    }
    return node
  }

  private func withControls(_ body: () throws -> Void) throws {
    try waitFor("Mission Control already in use", timeout: 4) { self.item("mc.spaces.list") == nil }
    pause(0.45)
    guard item("mc.spaces.list") == nil else { throw Blocked("Mission Control busy") }
    try toggle()
    defer {
      if item("mc.spaces.list") != nil { try? toggle() }
      try? waitFor("Mission Control remained open") { self.item("mc.spaces.list") == nil }
      pause(0.85)
    }
    try waitFor("Mission Control list unavailable") { self.item("mc.spaces.list") != nil }
    pause(0.8)
    try body()
    pause(0.55)
  }

  private func button(_ target: UInt64) throws -> AXUIElement {
    var resolved: AXUIElement?
    try waitFor("No stable desktop list", timeout: 2.5) {
      resolved = self.item("mc.spaces.list")
      return resolved != nil
    }
    guard let list = resolved else { throw Blocked("No desktop list") }
    let buttons = elements(list)
    let map = try reader.map()
    return buttons[try map.index(for: target, buttonCount: buttons.count)]
  }

  func create() throws -> UInt64 {
    try Checks.mayCreate(
      access: AXIsProcessTrusted(), map: original, displays: NSScreen.screens.count)
    guard created == nil else { throw Blocked("No spare test desktop slot") }
    try withControls {
      let before = try reader.map()
      guard before.ids == original.ids, before.current == original.current,
        let plus = item("mc.spaces.add")
      else { throw Blocked("Desktop changed or add button missing") }
      _ = try button(original.current)
      try press(plus)
      try waitFor("No new Space appeared") { try self.reader.map().ids.count > before.ids.count }
      created = try reader.map().added(since: before)
    }
    guard let id = created else { throw Blocked("Creation unverified") }
    return id
  }

  func go(_ target: UInt64, returningToSession: Bool = false) throws {
    guard
      target == created || target == original.current
        || (returningToSession && original.regular.contains(target))
    else {
      throw Blocked("Unrelated desktop")
    }
    if try reader.map().current != target {
      try withControls {
        let entry = try button(target)
        try press(entry)
        try waitFor("Space switch did not settle") { self.item("mc.spaces.list") == nil }
      }
    }
    try waitFor("Wrong active desktop") { try self.reader.map().current == target }
    pause(0.5)
    guard try reader.map().current == target else { throw Blocked("Focus changed after switch") }
  }

  // Only remove a newly created, empty, inactive desktop. Never remove a
  // pre-existing Space or one that has acquired a user window during a run.
  private func empty(_ target: UInt64, ignoringMissionControl: Bool = false) throws -> Bool {
    guard
      let rows = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID)
        as? [[String: Any]]
    else { throw Blocked("Cannot inventory the test desktop") }
    for row in rows where (row[kCGWindowLayer as String] as? Int) == 0 {
      guard let id = row[kCGWindowNumber as String] as? CGWindowID else {
        throw Blocked("Missing window ID")
      }
      if try reader.membership(id).contains(target) {
        if ignoringMissionControl, let pid = row[kCGWindowOwnerPID as String] as? pid_t,
          let app = NSRunningApplication(processIdentifier: pid),
          ["com.apple.dock", "com.apple.WindowManager"].contains(app.bundleIdentifier ?? "")
        {
          continue
        }
        return false
      }
    }
    return true
  }
  func restore() throws {
    guard let target = created else { return }
    try go(original.current)
    try waitFor("Test desktop contains windows. Left it in place.", timeout: 3) {
      try self.empty(target)
    }
    try withControls {
      let current = try reader.map()
      guard Checks.canRemove(target, initial: original, now: current)
      else { throw Blocked("Test desktop not provably empty. Left it in place.") }
      let entry = try button(target)
      guard try reader.map().ids == current.ids else { throw Blocked("Desktop order changed") }
      // Mission Control creates its own transient thumbnails. Exclude only these.
      guard try empty(target, ignoringMissionControl: true) else {
        throw Blocked("A window appeared during cleanup")
      }
      try press(entry, action: "AXRemoveDesktop")
      try waitFor("Removal not verified") { try !self.reader.map().ids.contains(target) }
    }
    let map = try reader.map()
    guard Set(map.ids) == Set(original.ids), map.current == original.current else {
      throw Blocked("Original desktops not verified")
    }
    created = nil
  }
}

func desktopRun(
  _ log: inout [String: Any], enter: Bool = true,
  test: (MissionControl, UInt64, inout [String: Any]) throws -> Void
) throws {
  _ = NSApplication.shared.setActivationPolicy(.accessory)
  let mc = try MissionControl()
  let oldWindows = try mc.reader.existingFrames()
  log["initialDesktopCount"] = mc.original.ids.count
  log["initialSpaceIDs"] = mc.original.ids
  log["originalSpace"] = mc.original.current
  defer {
    do {
      do { try mc.restore() } catch {
        log["firstCleanupIssue"] = String(describing: error)
        pause(1.25)
        try mc.restore()
      }
      let after = try mc.reader.map()
      log["restoredOriginalDesktopSet"] =
        Set(after.ids) == Set(mc.original.ids) && mc.original.current == after.current
      let newWindows = try mc.reader.existingFrames()
      let delta = Checks.unchanged(oldWindows, newWindows)
      log["preexistingFramesChecked"] = oldWindows.count - delta.missing
      log["preexistingFramesChanged"] = delta.changed
      log["preexistingFramesMissing"] = delta.missing
    } catch {
      log["cleanupError"] = String(describing: error)
      log["restoredOriginalDesktopSet"] = false
    }
  }
  let target = try mc.create()
  log["createdTestSpace"] = target
  if enter { try mc.go(target) }
  try test(mc, target, &log)
}

func exerciseWindows(_ mc: MissionControl, _ target: UInt64, _ log: inout [String: Any]) throws {
  let app = NSApplication.shared
  guard let frame = NSScreen.main?.visibleFrame, try mc.reader.map().current == target else {
    throw Blocked("Screen not ready")
  }
  let frames = [
    CGRect(
      x: frame.minX + 30, y: frame.minY + 60, width: frame.width * 0.4, height: frame.height * 0.65),
    CGRect(
      x: frame.midX + 10, y: frame.minY + 60, width: frame.width * 0.4, height: frame.height * 0.65),
  ]
  var windows: [Int: NSWindow] = [:]
  defer {
    for w in windows.values { w.close() }
    pause(0.3)
  }
  func launch() throws -> [CGWindowID] {
    try mc.go(target)
    windows = windows.filter { $0.value.isVisible }
    try Checks.reconcile(slots: frames.indices, windows: &windows) { i in
      guard try mc.reader.map().current == target else { throw Blocked("Desktop changed") }
      let rect = frames[i]
      let window = NSWindow(
        contentRect: rect, styleMask: [.titled, .closable, .resizable], backing: .buffered,
        defer: false)
      window.title = "Profile test " + String(i + 1)
      window.isReleasedWhenClosed = false
      window.setFrame(rect, display: true)
      window.orderFrontRegardless()
      return window
    }
    pause(0.7)
    let ids = try frames.indices.map { i -> CGWindowID in
      guard let window = windows[i], window.windowNumber > 0 else {
        throw Blocked("Missing test window")
      }
      return CGWindowID(window.windowNumber)
    }
    guard Set(ids).count == 2 else { throw Blocked("Duplicate test window identity") }
    return ids
  }
  let ids = try launch()
  func verify(_ active: UInt64) throws {
    guard try mc.reader.map().current == active else { throw Blocked("Unexpected active desktop") }
    for i in frames.indices {
      guard let window = windows[i], try mc.reader.membership(ids[i]) == [target],
        window.isOnActiveSpace == (target == active),
        window.frame.equalTo(frames[i].integral)
          || approximatelyEqual(window.frame, frames[i])
      else { throw Blocked("Frame or desktop membership mismatch for fixture " + String(i + 1)) }
    }
  }
  try verify(target)
  log["windowsVerified"] = ids.count
  log["frames"] = frames.indices.compactMap { windows[$0].map { NSStringFromRect($0.frame) } }
  let first = try mc.reader.map().ids
  try mc.go(mc.original.current)
  try verify(mc.original.current)
  guard try launch() == ids else { throw Blocked("Relaunch changed window identities") }
  try verify(target)
  let after = try mc.reader.map().ids
  log["orderChanged"] = first != after
  log["roundTrip"] = "passed"
  guard try launch() == ids else { throw Blocked("Repeat changed window identities") }
  try verify(target)
  let visible = app.windows.filter {
    $0.isVisible && $0.windowNumber > 0 && $0.styleMask.contains(.titled)
  }
  guard visible.count == 2, Set(visible.map { CGWindowID($0.windowNumber) }) == Set(ids) else {
    throw Blocked("Unexpected duplicate test window")
  }
  log["repeatWithoutDuplicates"] = true
  log["verifiedLaunches"] = 3
}

func approximatelyEqual(_ a: CGRect, _ b: CGRect) -> Bool {
  abs(a.minX - b.minX) <= 2 && abs(a.minY - b.minY) <= 2 && abs(a.width - b.width) <= 2
    && abs(a.height - b.height) <= 2
}
