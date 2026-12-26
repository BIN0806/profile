import AppKit

// Compiled separately from the distributed app. Only populated lab fixtures qualify.
@main
enum ChatPair {
  static func main() {
    var log = [String: Any]()
    var ok = false
    do {
      try verify(&log)
      ok = log["cleanup"] as? Bool == true
    } catch {
      log["blocked"] = String(describing: error)
    }
    log["passed"] = ok
    let out = try! JSONSerialization.data(
      withJSONObject: log, options: [.sortedKeys, .prettyPrinted])
    print(String(decoding: out, as: UTF8.self))
    if !ok { exit(2) }
  }

  static func verify(_ log: inout [String: Any]) throws {
    guard ProcessInfo.processInfo.environment["PROFILE_LAB"] != nil, AXIsProcessTrusted()
    else { throw Blocked("Use a dedicated test directory with Accessibility enabled") }
    let fixture = try Fixtures.load()
    let markers = Set(fixture.entries.compactMap(\.marker))
    guard markers.count == 2,
      markers.allSatisfy({ $0.hasPrefix("Profile test ") && $0.count == 29 }),
      NSPasteboard.general.types?.isEmpty != false
    else { throw Blocked("Check lab markers and empty clipboard") }
    let host = try application(hostID)
    let reader = try SpaceReader()
    let desktop = try reader.map().current
    let geometry = try Geometry.current()
    let was = NSWorkspace.shared.frontmostApplication
    let before = try reader.existingFrames(owner: host.processIdentifier)
    let existing = try hostWindows(host, reader: reader)
    let protected = Set(before.keys).union(existing.keys)
    let mapped = before.filter { !$0.value.spaces.isEmpty }
    var created = [CGWindowID: AXUIElement]()
    defer {
      pause(0.6)
      for (n, w) in created where !protected.contains(n) {
        let check = inspect(w, fixtures: fixture)
        guard
          check.bodyID != nil
            || (check.webAreas == 1 && check.document == nil && check.contextCandidates.count == 2
              && check.markerCount == 0 && !check.answerVisible),
          !check.busy, check.complete, clearInputs(w),
          (try? reader.number(w)) == n, (try? reader.membership(n)) == [desktop],
          let close: AXUIElement = attribute(w, "AXCloseButton"),
          let owner: AXUIElement = attribute(close, "AXWindow"), (try? reader.number(owner)) == n
        else { continue }
        try? press(close)
      }
      pause(0.8)
      if let after = try? reader.existingFrames(owner: host.processIdentifier) {
        let delta = Checks.unchanged(mapped, after)
        let extra = after.filter { !$0.value.spaces.isEmpty && !protected.contains($0.key) }
        log["changedOriginals"] = delta.changed
        log["missingOriginals"] = delta.missing
        log["extraWindows"] = extra.count
        log["cleanup"] = delta.changed == 0 && delta.missing == 0 && extra.isEmpty
      }
      if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == hostID
        && was?.bundleIdentifier != hostID
      {
        was?.activate(options: [])
      }
    }
    var items = [RuntimeItem]()
    var meta = [String: LocalChat]()
    for (i, entry) in fixture.entries.enumerated() {
      let key = UUID().uuidString
      items.append(
        RuntimeItem(
          id: key, kind: "codex", target: "codex://threads/" + entry.id.uuidString,
          layout: i == 0 ? "left" : "right", reuse: "ask", frames: nil, browser: nil))
      meta[key] = LocalChat(id: entry.id, title: fixture.title, activity: "unknown")
    }
    func run(_ bindings: [String: WindowRef]) -> [[String: Any]] {
      let req = RuntimeRequest(
        action: "launch", desktop: false, space: desktop, items: items, browserLayout: nil,
        browserFrames: nil, chats: bindings.isEmpty ? meta : [:], selection: nil, contents: nil,
        bindings: bindings, approved: nil)
      return resumeChats(items, request: req, reader: reader, geometry: geometry, space: desktop) {
        n, w in
        if !protected.contains(n) { created[n] = w }
      }
    }
    let rows = run([:])
    log["observedFresh"] = created.count
    log["results"] = rows.compactMap { $0["message"] as? String }
    log["exactLinks"] = rows.filter { $0["verifiedChat"] as? Bool == true }.count
    guard created.count == 2 else { throw Blocked("Expected two new native windows") }
    var bindings = [String: WindowRef]()
    var confirmed = Set<UUID>()
    for row in rows {
      guard let id = row["id"] as? String, row["verifiedChat"] as? Bool == true,
        let raw = row["binding"] as? [String: Any]
      else { throw Blocked("No matching link") }
      let ref = try JSONDecoder().decode(
        WindowRef.self, from: JSONSerialization.data(withJSONObject: raw))
      guard let win = created[ref.number], let exact = inspect(win, fixtures: fixture).bodyID,
        exact == meta[id]?.id, ref.chatID == exact, try reader.membership(ref.number) == [desktop],
        confirmed.insert(exact).inserted
      else { throw Blocked("Message and link differ") }
      bindings[id] = ref
    }
    log["distinctMessages"] = confirmed.count
    log["framesConfirmed"] = rows.filter { $0["state"] as? String == "ready" }.count
    let reused = run(bindings)
    log["reused"] =
      reused.filter { $0["state"] as? String == "ready" && $0["binding"] == nil }.count
    guard created.count == 2, reused.count == 2,
      reused.allSatisfy({ $0["state"] as? String == "ready" && $0["binding"] == nil })
    else { throw Blocked("Repeat did not reuse windows") }
    guard rows.allSatisfy({ $0["state"] as? String == "ready" }) else {
      throw Blocked("Frame mismatch")
    }
  }
  static func clearInputs(_ w: AXUIElement) -> Bool {
    var q = [w]
    var i = 0
    while i < q.count && i < 2000 {
      let el = q[i]
      i += 1
      let role = string(el, "AXRole")
      if ["AXSheet", "AXDialog", "AXMenu"].contains(role) { return false }
      if role == "AXTextArea" && ChatIdentity.hasDraft(string(el, "AXValue")) { return false }
      q += elements(el)
    }
    return i == q.count
  }
}
