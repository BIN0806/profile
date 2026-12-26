import AppKit

struct Fixtures: Decodable {
  struct Entry: Decodable {
    let id: UUID
    let marker: String?
  }
  let title: String
  let entries: [Entry]
  static func load() throws -> Fixtures {
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
      .appendingPathComponent(".build")
    var directory = root
    if let folder = ProcessInfo.processInfo.environment["PROFILE_LAB"] {
      guard folder.hasPrefix("profile-lab."), !folder.contains("/"), !folder.contains("..") else {
        throw Blocked("Invalid lab path")
      }
      directory = root.appendingPathComponent(folder)
    }
    let path = directory.appendingPathComponent("fixture-threads.json")
    guard let data = try? Data(contentsOf: path),
      let input = try? JSONDecoder().decode(Self.self, from: data),
      input.title == "Profile • Phase 0 fixture", input.entries.count == 2,
      Set(input.entries.map(\.id)).count == 2
    else { throw Blocked("Need a local manifest with two distinct disposable chat IDs") }
    return input
  }
}

func idString(_ element: AXUIElement, _ key: String) -> String {
  if let url: URL = attribute(element, key) { return url.absoluteString }
  return string(element, key)
}

struct SidebarResult {
  var visited = 0
  var roles: [String: Int] = [:]
  var searchButtons = [AXUIElement]()
  var searchFields = [AXUIElement]()
  var idBearingControls = 0
  var hints = Set<String>()
  var named = 0
  var contextCandidates = [AXUIElement]()
  var ancestorRoles = Set<String>()
  var contextActions = Set<String>()
  var markerCount = 0
  var seenIDs = Set<UUID>()
  var answerVisible = false
  var bodyID: UUID? {
    guard complete, webAreas == 1, answerVisible, seenIDs.count == 1, let id = seenIDs.first,
      document == nil || document == id
    else { return nil }
    return id
  }
  var popouts = [AXUIElement]()
  var busy = false
  var controlsFound = Set<String>()
  var webAreas = 0
  var targets: [UUID: [AXUIElement]] = [:]
  var actions = Set<String>()
  var document: UUID?
  var complete = false
  var focusedDocument: UUID? { complete && webAreas == 1 ? document : nil }
}

// Lab only. Require an accessibility hit on the exact fixture label in the
// newly created window. Never send a mouse event to the global event stream.
func clickFixtureLabel(
  _ label: AXUIElement, button: AXUIElement, title: String,
  host: NSRunningApplication, id: CGWindowID, reader: SpaceReader, focused: () throws -> Bool
) throws {
  guard let bounds = frame(of: label), bounds.width > 1, bounds.height > 1,
    let owner: AXUIElement = attribute(label, "AXWindow"), try reader.number(owner) == id,
    string(label, "AXValue") == title, let outer = frame(of: owner)
  else { throw Blocked("Invalid test label geometry") }
  let point = CGPoint(x: bounds.midX, y: bounds.midY)
  var hit: AXUIElement?
  guard outer.contains(point),
    AXUIElementCopyElementAtPosition(controls(host), Float(point.x), Float(point.y), &hit)
      == .success,
    let hit, CFEqual(hit, label) || CFEqual(hit, button),
    let clicked: AXUIElement = attribute(hit, "AXWindow"), try reader.number(clicked) == id,
    try focused(),
    CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .leftMouseDown) > 0.6,
    let down = CGEvent(
      mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: point,
      mouseButton: .left),
    let up = CGEvent(
      mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left
    )
  else { throw Blocked("Could not verify an unobstructed disposable label") }
  for event in [down, up] {
    event.setIntegerValueField(.mouseEventClickState, value: 1)
    event.postToPid(host.processIdentifier)
  }
}

// Inspect only an isolated test window. Never persist text or other conversations' URLs.
func inspect(_ window: AXUIElement, fixtures: Fixtures) -> SidebarResult {
  var result = SidebarResult()
  let ids = Set(fixtures.entries.map(\.id))
  var queue = [window]
  let start = ProcessInfo.processInfo.systemUptime
  while result.visited < min(queue.count, 1600), ProcessInfo.processInfo.systemUptime - start < 6 {
    let node = queue[result.visited]
    result.visited += 1
    let role = string(node, "AXRole")
    if ["AXButton", "AXMenuItem", "AXStaticText", "AXMenuButton"].contains(role) {
      for name in ["AXDescription", "AXTitle", "AXValue"].map({ string(node, $0).lowercased() }) {
        if [
          "copy chat deep link", "copy deep link", "copy link", "copy thread link",
          "open in new window", "open chat in new window", "pop out chat", "pop out",
          "open in pop-out window", "open in floating window", "copy conversation path",
          "copy thread id", "copy chat id",
        ].contains(name) {
          result.contextActions.insert(name)
        }
      }
    }
    result.roles[role, default: 0] += 1
    if ["AXButton", "AXGroup", "AXLink", "AXMenuButton"].contains(role) {
      let titles = ["AXDescription", "AXTitle", "AXHelp"].map { string(node, $0).lowercased() }
      for candidate in [
        "pop out", "pop out chat", "open in new window", "open chat in new window",
        "copy chat deep link", "copy conversation path", "stop generating", "stop generation",
        "stop response", "stop", "send", "send message", "search chats", "search",
        "search all chats", "open command menu", "quick open", "find a chat",
      ] where titles.contains(where: { $0 == candidate || $0.hasPrefix(candidate + " (") }) {
        result.controlsFound.insert(candidate)
        if candidate.hasPrefix("stop") { result.busy = true }
        if candidate.hasPrefix("pop out") || candidate.hasSuffix("in new window") {
          result.popouts.append(node)
        }
      }
      if titles.contains(where: {
        [
          "search chats", "search", "search threads", "search conversations", "search all chats",
          "find a chat",
        ].contains($0)
          || $0.hasPrefix("search chats ") || $0.hasPrefix("search chats…")
      }) {
        result.searchButtons.append(node)
      }
    }
    if role == "AXTextField" {
      let hints = ["AXPlaceholderValue", "AXTitle", "AXDescription"].map {
        string(node, $0).lowercased()
      }
      if string(node, "AXSubrole") == "AXSearchField"
        || hints.contains(where: { $0.contains("search") })
      {
        result.searchFields.append(node)
      }
    }
    if role == "AXWebArea" {
      result.webAreas += 1
      if let id = threadID(idString(node, "AXURL")), ids.contains(id) {
        result.document = id
      }
    }
    if ["AXButton", "AXLink", "AXRow", "AXStaticText", "AXGroup"].contains(role) {
      let labels = ["AXTitle", "AXDescription", "AXValue"].map { string(node, $0) }
      let named = labels.contains(where: { $0.contains(fixtures.title) })
      let markers = fixtures.entries.filter { entry in
        guard let marker = entry.marker, marker.hasPrefix("Profile test "), marker.count == 29
        else { return false }
        return labels.contains { $0.contains(marker) }
      }
      if !markers.isEmpty { result.markerCount += 1 }
      if role == "AXStaticText" {
        if labels.contains(where: { $0.contains("Fixture ready.") }) { result.answerVisible = true }
        for marker in markers {
          result.seenIDs.insert(marker.id)
        }
      }
      for hint in [
        "Search chats", "Search threads", "Find chat", "Quick open", "Search conversations",
      ] where labels.contains(where: { $0.localizedCaseInsensitiveContains(hint) }) {
        result.hints.insert(hint)
      }
      let matchingIDs = Set(
        ["AXURL", "AXIdentifier", "AXDocument", "AXDOMIdentifier"].compactMap {
          field -> UUID? in
          let value = idString(node, field)
          return threadID(value) ?? UUID(uuidString: value)
        }.filter { ids.contains($0) })
      let matchingID = matchingIDs.count == 1 ? matchingIDs.first : nil
      if matchingID != nil { result.idBearingControls += 1 }
      if named {
        result.named += 1
        var cursor: AXUIElement? = node
        for _ in 0..<6 {
          guard let item = cursor else { break }
          let kind = string(item, "AXRole")
          result.ancestorRoles.insert(kind)
          if kind == "AXWindow" || kind == "AXWebArea" { break }
          let found = fixtures.entries.filter { e in
            ["AXDOMIdentifier", "AXIdentifier", "AXURL", "AXDocument", "AXHelp", "AXDescription"]
              .contains { key in
                idString(item, key).lowercased().contains(e.id.uuidString.lowercased())
              }
          }
          var attr: CFArray?
          if AXUIElementCopyActionNames(item, &attr) == .success, let actions = attr as? [String] {
            if found.count == 1, let verified = found.first, actions.contains("AXPress"),
              result.targets[verified.id]?.contains(where: { CFEqual($0, item) }) != true
            {
              result.targets[verified.id, default: []].append(item)
            }
            if kind == "AXStaticText", actions.contains("AXShowMenu"),
              string(item, "AXValue") == fixtures.title,
              result.contextCandidates.contains(where: { CFEqual($0, item) }) == false
            {
              result.contextCandidates.append(item)
            }
          }
          cursor = attribute(item, "AXParent")
        }
      }
      if named || matchingID != nil || !markers.isEmpty {
        var names: CFArray?
        if AXUIElementCopyActionNames(node, &names) == .success, let list = names as? [String] {
          result.actions.formUnion(list)
          if let id = matchingID, named, list.contains("AXPress"),
            result.targets[id]?.contains(where: { CFEqual($0, node) }) != true
          {
            result.targets[id, default: []].append(node)
          } else if matchingIDs.isEmpty, markers.count == 1, let selected = markers.first,
            ["AXButton", "AXLink", "AXRow"].contains(role), list.contains("AXPress")
          {
            result.targets[selected.id, default: []].append(node)
          }
        }
      }
    }
    queue += elements(node)
  }
  result.complete = result.visited == queue.count
  return result
}

func hostWindows(_ host: NSRunningApplication, reader: SpaceReader) throws -> [CGWindowID:
  AXUIElement]
{
  let root = controls(host)
  guard let list: [AXUIElement] = attribute(root, "AXWindows") else {
    throw Blocked("No native window list")
  }
  var windows = [CGWindowID: AXUIElement]()
  for el in list {
    let id = try reader.number(el)
    guard windows[id] == nil else { throw Blocked("Ambiguous window identity") }
    windows[id] = el
  }
  return windows
}

func exerciseCodex(
  _ log: inout [String: Any], target: UInt64? = nil, placement: MissionControl? = nil,
  correctOnly: Bool = false
) throws {
  let fixtures = try Fixtures.load()
  let host = try application(hostID)
  guard AXIsProcessTrusted() else { throw Blocked("No Accessibility permission") }
  let reader = try SpaceReader()
  let allOriginal = try reader.existingFrames(owner: host.processIdentifier)
  let initial = try hostWindows(host, reader: reader)
  var protectedIDs = Set(initial.keys).union(allOriginal.keys)
  log["baselineAcrossSpaces"] = allOriginal.count
  let mapped = allOriginal.filter { !$0.value.spaces.isEmpty }
  log["baselineWithMembership"] = mapped.count
  let original = NSWorkspace.shared.frontmostApplication
  let protected = try initial.mapValues { try ProtectedWindow($0, reader: reader) }
  let hostElement = controls(host)
  let previous: Bool? = attribute(hostElement, "AXManualAccessibility")
  let enhancedRequest =
    previous == false
    && AXUIElementSetAttributeValue(
      hostElement, "AXManualAccessibility" as CFString, kCFBooleanTrue) == .success
  log["axEnhanced"] = enhancedRequest || previous == true
  log["axStateReadable"] = previous != nil
  defer {
    if enhancedRequest {
      log["axStateRestored"] =
        AXUIElementSetAttributeValue(
          hostElement, "AXManualAccessibility" as CFString, kCFBooleanFalse) == .success
    }
  }
  let initialDesktop = try reader.map()
  let start = target ?? initialDesktop.current
  log["requestedDesktop"] = start
  log["activeBeforeLaunch"] = initialDesktop.current
  let origin = correctOnly ? placement?.original.current : start
  guard initialDesktop.current == origin, initialDesktop.regular.contains(start) else {
    throw Blocked("Requested desktop is no longer active")
  }
  log["before"] = initial.count
  let commands = hostMenu(host).filter { string($0, "AXTitle") == "New Window" }
  log["availableCommands"] = hostMenu(host).map { string($0, "AXTitle") }.filter {
    [
      "Search Chats", "Search Threads", "Copy Chat Deep Link", "Copy Conversation Path",
      "Open Command Menu", "Pop Out Chat", "Open in New Window", "Copy Deep Link",
      "Copy Thread Link",
    ].contains($0)
  }
  guard commands.count == 1 else { throw Blocked("No unambiguous New Window command") }
  var created: [CGWindowID: AXUIElement] = [:]
  defer {
    for (id, node) in created {
      if !protectedIDs.contains(id), let current = try? reader.number(node), current == id,
        let button: AXUIElement = attribute(node, "AXCloseButton")
      {
        try? press(button)
      }
    }
    pause(0.6)
    if correctOnly, let placement { try? placement.go(placement.original.current) }
    let remaining = try? hostWindows(host, reader: reader)
    log["originalWindowsRestored"] = remaining.map { Set($0.keys) == Set(initial.keys) } ?? false
    if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == hostID
      && original?.bundleIdentifier != hostID
    {
      original?.activate(options: [])
    }
    let comparisons = protected.map { (key, saved) -> String in
      let other = try? remaining?[key].map { try ProtectedWindow($0, reader: reader) }
      return saved.compare(other)
    }
    log["originalWindowChecks"] = comparisons.sorted()
    if let now = try? reader.existingFrames(owner: host.processIdentifier) {
      let actual = Checks.unchanged(mapped, now)
      log["mappedWindowsChanged"] = actual.changed
      log["mappedWindowsMissing"] = actual.missing
      let delta = Checks.unchanged(allOriginal, now)
      log["originalAcrossSpacesMissing"] = delta.missing
      log["originalAcrossSpacesChanged"] = delta.changed
      let remainingIDs = Set(created.keys).intersection(now.keys)
      log["remainingTestRecords"] = remainingIDs.count
      log["remainingMappedTestWindows"] =
        remainingIDs.filter { now[$0]?.spaces.isEmpty == false }.count
    }
  }
  guard let screen = NSScreen.screens.first else { throw Blocked("Display unavailable") }
  let area = screen.visibleFrame
  let positions = splitFrames(visible: area, screenHeight: screen.frame.height)
  var identities = [CGWindowID: UUID]()
  var requested = [CGWindowID: CGRect]()
  for (slot, entry) in fixtures.entries.enumerated() {
    let signal: ActivitySignal =
      CommandLine.arguments.contains("lab-pair") ? labActivity(slot) : .unknown
    guard signal != .active else { throw Blocked("A test conversation is active") }
    let retry = correctOnly && slot == 1
    let before = try hostWindows(host, reader: reader)
    // The Accessibility inventory varies by Space. A known off-screen window
    // becoming visible is never a new test window.
    guard try reader.map().current == (retry ? start : origin) else {
      throw Blocked("Desktop changed before the next window")
    }
    guard
      Checks.onlyFixtures(
        visible: Set(before.keys), protected: protectedIDs, created: Set(created.keys))
    else { throw Blocked("Test window missing or unrelated new window appeared") }
    let menu = hostMenu(host).filter { string($0, "AXTitle") == "New Window" }
    guard menu.count == 1, let newAction = menu.first else {
      throw Blocked("New Window became unavailable")
    }
    try press(newAction)
    var fresh = [CGWindowID: AXUIElement]()
    try waitFor("No distinct new native window") {
      let now = try hostWindows(host, reader: reader)
      fresh = now.filter { before[$0.key] == nil && !protectedIDs.contains($0.key) }
      return !fresh.isEmpty
    }
    guard fresh.count == 1, let (id, window) = fresh.first,
      string(window, "AXSubrole") == "AXStandardWindow"
    else {
      throw Blocked("Cannot uniquely identify a new standard window")
    }
    func ownsFocus() throws -> Bool {
      guard let el: AXUIElement = attribute(controls(host), "AXFocusedWindow") else { return false }
      return try reader.number(el) == id
    }
    try waitFor("Cannot verify test window focus") { try ownsFocus() }
    guard
      Checks.freshWindow(
        id, preexisting: protectedIDs, opened: Set(created.keys), focused: id,
        candidates: fresh.count)
    else { throw Blocked("Window existed on another desktop. Left it untouched.") }
    created[id] = window
    log["newNativeWindows"] = slot + 1
    pause(1.2)
    let active = try reader.map().current
    log["activeAfterLaunch" + String(slot)] = active
    let membership = try reader.membership(id)
    log["observedMembership" + String(slot)] = membership.sorted()
    if let placement, active != start || membership != [start] {
      do {
        log["corrected" + String(slot)] = try placement.correct(
          id, protected: protectedIDs, target: start
        ) {
          guard let current = created[id], try reader.number(current) == id else { return false }
          return try ownsFocus()
        }
        log["afterCorrection" + String(slot)] = try reader.membership(id).sorted()
      } catch {
        // One bounded retry, only in the deliberately misplaced blank-window test.
        // Refuse to close an unrelated, previously used or newly busy window.
        guard correctOnly, !retry, slot == 0, created.count == 1, try reader.number(window) == id,
          try ownsFocus(), membership == [initialDesktop.current],
          try reader.membership(id) == membership,
          let close: AXUIElement = attribute(window, "AXCloseButton")
        else { throw error }
        let state = inspect(window, fixtures: fixtures)
        guard state.complete, !state.busy, state.document == nil, state.markerCount == 0,
          try ownsFocus(), try reader.number(window) == id
        else { throw error }
        log["directTransferIssue"] = String(describing: error)
        try press(close)
        try waitFor("First blank window did not close") {
          try selfContainedCleanup(host, reader: reader, id: id)
        }
        created.removeValue(forKey: id)
        protectedIDs.insert(id)
        try placement.go(start)
        let records = try reader.existingFrames(owner: host.processIdentifier)
        guard records.allSatisfy({ protectedIDs.contains($0.key) || $0.value.spaces.isEmpty })
        else {
          throw Blocked("An unrelated window appeared during the retry")
        }
        log["retriedBlankWindow"] = true
        continue
      }
    } else {
      try Checks.verifyPlacement(target: start, active: active, membership: membership)
    }
    if correctOnly, let placement {
      guard retry || log["corrected0"] as? Bool == true, try reader.membership(id) == [start],
        try reader.number(window) == id
      else { throw Blocked("Codex transfer not verified") }
      let again = try placement.correct(id, protected: protectedIDs, target: start) {
        try reader.number(window) == id
      }
      guard !again else { throw Blocked("Unexpected second move") }
      log["desktopReached"] = true
      log["verifiedCorrection"] = true
      log["placementMethod"] = retry ? "recreatedOnTarget" : "moved"
      return
    }
    guard try ownsFocus() else { throw Blocked("Focus changed before placement") }
    let rect = positions[slot]
    let placed = position(window, rect)
    pause(1.5)
    requested[id] = rect
    log["placementRequested" + String(slot)] = placed
    var view = inspect(window, fixtures: fixtures)
    if (view.roles[""] ?? 0) > 0 || view.visited < 24 || view.named == 0 {
      pause(1.2)
      view = inspect(window, fixtures: fixtures)
    }
    var row: [String: Any] = [
      "searchButtons": view.searchButtons.count, "searchHints": view.hints.sorted(),
      "nativeControls": view.controlsFound.sorted(), "popOutCandidates": view.popouts.count,
    ]
    if view.targets[entry.id] == nil, view.searchButtons.count == 1, try ownsFocus(), !view.busy,
      let searchOwner: AXUIElement = attribute(view.searchButtons[0], "AXWindow"),
      try reader.number(searchOwner) == id
    {
      try press(view.searchButtons[0])
      pause(0.65)
      let modal = inspect(window, fixtures: fixtures)
      row["searchFields"] = modal.searchFields.count
      if modal.searchFields.count == 1, let field = modal.searchFields.first,
        try ownsFocus(), string(field, "AXValue").isEmpty,
        attribute(field, "AXFocused") as Bool? == true
      {
        let query = entry.marker ?? fixtures.title
        row["searchApplied"] =
          AXUIElementSetAttributeValue(field, "AXValue" as CFString, query as CFString)
          == .success
        row["searchTextVerified"] = string(field, "AXValue") == query
        pause(1.5)
        view = inspect(window, fixtures: fixtures)
      }
    }
    row["fixtureIDsExposed"] = view.idBearingControls
    row["nodes"] = view.visited
    row["webAreas"] = view.webAreas
    row["matchingLabels"] = view.named
    row["matchingMarkers"] = view.markerCount
    row["busySignal"] = view.busy
    row["ancestorRoles"] = view.ancestorRoles.sorted()
    row["exactTitleMenus"] = view.contextCandidates.count
    row["contextActions"] = view.contextActions.sorted()
    row["scanComplete"] = view.complete
    row["verifiedTargets"] = view.complete ? view.targets.values.filter { $0.count == 1 }.count : 0
    row["matchingActions"] = view.actions.sorted()
    log["fixture" + String(slot)] = row
    // Lab-only experiment. The two probes use the same reserved title and distinct random
    // message markers. Verify by reading the visible message and reply, never by row order.
    if CommandLine.arguments.contains("lab-pair") {
      let sight: ActivitySignal = view.busy ? .active : .unknown
      log["serverActivity" + String(slot)] = signal.rawValue
      log["accessibilityActivity" + String(slot)] = sight.rawValue
      log["existingWindowPolicy" + String(slot)] =
        ReuseDecision.evaluate(server: signal, accessibility: sight, sameConversation: false)
        .rawValue
      guard try ownsFocus() else { throw Blocked("The new window lost focus before selection") }
      guard ProcessInfo.processInfo.environment["PROFILE_LAB"] != nil, view.complete, !view.busy,
        view.contextCandidates.count == 2, view.markerCount == 0,
        fixtures.entries.allSatisfy({
          $0.marker?.hasPrefix("Profile test ") == true && $0.marker?.count == 29
        }),
        Set(fixtures.entries.compactMap(\.marker)).count == 2,
        try ownsFocus()
      else { throw Blocked("Need two dedicated test rows in a fresh window") }
      var element: AXUIElement? = view.contextCandidates[slot]
      for _ in 0..<4 {
        guard let el = element, string(el, "AXRole") != "AXButton" else { break }
        element = attribute(el, "AXParent")
      }
      guard let button = element, string(button, "AXRole") == "AXButton",
        let owner: AXUIElement = attribute(button, "AXWindow"), try reader.number(owner) == id,
        string(view.contextCandidates[slot], "AXValue") == fixtures.title,
        try ownsFocus()
      else { throw Blocked("No scoped disposable chat button") }
      try Checks.verifyPlacement(
        target: start, active: reader.map().current, membership: reader.membership(id))
      if CommandLine.arguments.contains("label-click") {
        try clickFixtureLabel(
          view.contextCandidates[slot], button: button, title: fixtures.title, host: host, id: id,
          reader: reader, focused: ownsFocus)
        log["scopedClick" + String(slot)] = true
      } else {
        try press(button)
      }
      pause(1.2)
      var selected = inspect(window, fixtures: fixtures)
      if selected.bodyID == nil {
        pause(1)
        selected = inspect(window, fixtures: fixtures)
      }
      log["selected" + String(slot)] =
        [
          "controls": selected.controlsFound.sorted(), "reply": selected.answerVisible,
          "markerCount": selected.seenIDs.count, "popOuts": selected.popouts.count,
          "directID": selected.focusedDocument != nil, "busy": selected.busy,
          "nodes": selected.visited, "allMarkers": selected.markerCount,
          "matchedLabels": selected.named, "actions": selected.contextActions.sorted(),
          "complete": selected.complete,
        ] as [String: Any]
      var copied: UUID?
      if !selected.busy, try ownsFocus(), selected.bodyID == nil, selected.focusedDocument == nil {
        copied = try copyTestLink(host: host, fixtures: fixtures, focused: ownsFocus, log: &log)
      }
      if let copied, let marker = selected.bodyID, copied != marker {
        throw Blocked("Conflicting fixture identity")
      }
      guard !selected.busy, let readID = selected.focusedDocument ?? copied ?? selected.bodyID,
        let index = fixtures.entries.firstIndex(where: { $0.id == readID }),
        !identities.values.contains(readID), try ownsFocus()
      else { throw Blocked("No distinct confirmed message marker and reply in the new window") }
      log["selectedSlot" + String(slot)] = index
      if CommandLine.arguments.contains("popout") {
        guard selected.complete, selected.popouts.count == 1, let popout = selected.popouts.first,
          let panel: AXUIElement = attribute(popout, "AXWindow"), try reader.number(panel) == id,
          try ownsFocus(), try reader.membership(id) == [start]
        else {
          throw Blocked("No unique window-scoped pop-out control on the confirmed fixture")
        }
        let prior = try reader.existingFrames(owner: host.processIdentifier)
        try press(popout)
        pause(1.25)
        let candidates = try hostWindows(host, reader: reader).filter {
          !protectedIDs.contains($0.key) && prior[$0.key] == nil && created[$0.key] == nil
        }
        guard candidates.count == 1, let (childID, child) = candidates.first,
          let newFocus: AXUIElement = attribute(controls(host), "AXFocusedWindow"),
          try reader.number(newFocus) == childID
        else { throw Blocked("Pop-out produced no identifiable new window") }
        created[childID] = child
        let childView = inspect(child, fixtures: fixtures)
        guard !childView.busy, childView.bodyID == readID || childView.focusedDocument == readID,
          try reader.membership(childID) == [start]
        else { throw Blocked("Pop-out identity unconfirmed") }
        log["verifiedPopOut" + String(slot)] = true
        identities[childID] = readID
        requested.removeValue(forKey: id)
        requested[childID] = positions[index]
        _ = position(child, positions[index])
        continue
      }
      identities[id] = readID
      requested[id] = positions[index]
      if index != slot { _ = position(window, positions[index]) }
      continue
    }
    if CommandLine.arguments.contains("popout") {
      guard view.complete, !view.busy, try ownsFocus(),
        let candidate = view.contextCandidates.first,
        let owner: AXUIElement = attribute(candidate, "AXWindow"), try reader.number(owner) == id
      else {
        throw Blocked("Could not identify an exact disposable chat title for menu inspection")
      }
      try press(candidate, action: "AXShowMenu")
      pause(0.5)
      let menuView = inspect(window, fixtures: fixtures)
      log["contextCommands"] = menuView.contextActions.sorted()
      log["popOutControls"] = menuView.popouts.count
      log["nativeMenus"] = menuView.roles["AXMenu"] ?? 0
      throw Blocked(
        "Inspected the disposable chat menu only. No unique conversation verified for pop-out.")
    }
    // Target only a positively identified fixture inside the newly created window.
    // Never send a process-wide link or choose between chats based on the title.
    if view.complete, !view.busy, let matches = view.targets[entry.id], matches.count == 1,
      let button = matches.first, try ownsFocus(), try reader.number(window) == id,
      let owner: AXUIElement = attribute(button, "AXWindow"), try reader.number(owner) == id
    {
      try Checks.verifyPlacement(
        target: start, active: reader.map().current, membership: reader.membership(id))
      try press(button)
      pause(1.2)
      identities[id] = entry.id
    }
  }
  pause(0.6)
  let all = try hostWindows(host, reader: reader)
  guard
    Checks.onlyFixtures(visible: Set(all.keys), protected: protectedIDs, created: Set(created.keys))
  else { throw Blocked("Unexpected change in window count") }
  var observed = [CGWindowID: UUID]()
  var placed = 0
  var onSpace = 0
  for (id, w) in created {
    if requested[id] != nil, try reader.membership(id) == [start] { onSpace += 1 }
    if let actual = frame(of: w), let desired = requested[id] {
      if approximatelyEqual(actual, desired) { placed += 1 }
      log["frame" + String(positions.firstIndex(of: desired) ?? 0)] = NSStringFromRect(actual)
    }
    if identities[id] != nil {
      let final = inspect(w, fixtures: fixtures)
      observed[id] =
        CommandLine.arguments.contains("lab-pair") ? final.bodyID : final.focusedDocument
    }
  }
  log["matchedFrames"] = placed
  log["onIntendedDesktop"] = onSpace
  log["verifiedThreadCount"] = observed.count
  guard
    provesPair(expected: Set(fixtures.entries.map(\.id)), requested: identities, observed: observed)
  else {
    throw Blocked(
      "Could not verify two independently targeted native chats. No global link was sent.")
  }
  guard onSpace == 2, placed == 2, try reader.map().current == start else {
    throw Blocked("Window placement unverified")
  }
  if CommandLine.arguments.contains("lab-pair") {
    log["indirectFixturePair"] = "passed"
    throw Blocked("Test markers verified. A general per-window conversation ID is still required.")
  }
  log["targetedPair"] = "passed"
}

private func selfContainedCleanup(_ host: NSRunningApplication, reader: SpaceReader, id: CGWindowID)
  throws -> Bool
{
  let ax = try hostWindows(host, reader: reader)
  let records = try reader.existingFrames(owner: host.processIdentifier)
  return ax[id] == nil && (records[id]?.spaces.isEmpty ?? true)
}

func provesPair(expected: Set<UUID>, requested: [CGWindowID: UUID], observed: [CGWindowID: UUID])
  -> Bool
{
  expected.count == 2 && requested.count == 2 && Set(requested.values) == expected
    && requested == observed
}

func splitFrames(visible frame: CGRect, screenHeight: CGFloat) -> [CGRect] {
  let gap = CGFloat(12)
  let width = (frame.width - 3 * gap) / 2
  return (0...1).map { n in
    CGRect(
      x: frame.minX + gap + CGFloat(n) * (width + gap), y: screenHeight - frame.maxY + gap,
      width: width, height: frame.height - 2 * gap
    ).integral
  }
}

func position(_ window: AXUIElement, _ target: CGRect) -> Bool {
  var point = target.origin
  var size = target.size
  guard let p = AXValueCreate(.cgPoint, &point), let s = AXValueCreate(.cgSize, &size) else {
    return false
  }
  return AXUIElementSetAttributeValue(window, "AXSize" as CFString, s) == .success
    && AXUIElementSetAttributeValue(window, "AXPosition" as CFString, p) == .success
}
