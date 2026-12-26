import AppKit

var report: [String: Any] = ["system": ProcessInfo.processInfo.operatingSystemVersionString]
var failure: Int32 = 0
do {
  switch CommandLine.arguments.dropFirst().first ?? "preflight" {
  case "runtime":
    try runtime(&report)
  case "document-test":
    try documentTest(&report)
  case "preflight":
    report["host"] = hostInfo()
    let reader = try SpaceReader()
    let map = try reader.map()
    report["spaceCount"] = map.ids.count
    report["desktopIDs"] = map.ids
    report["activeDesktop"] = map.current
    if let host = try? application(hostID) {
      let records = try reader.existingFrames(owner: host.processIdentifier)
      let mapped = records.values.filter { !$0.spaces.isEmpty }
      report["hostFramesAcrossSpaces"] = records.count
      report["mappedHostWindows"] = mapped.count
      report["unassignedHostRecords"] = records.count - mapped.count
      report["mappedHostDesktops"] = Array(Set(mapped.flatMap { $0.spaces })).sorted()
    }
    report["onRegularDesktop"] = map.regular.contains(map.current)
    if AXIsProcessTrusted(), let host = try? application(hostID) {
      let windows = elements(controls(host), "AXWindows")
      report["verifiableHostWindows"] = try windows.filter {
        try !reader.membership(reader.number($0)).isEmpty
      }.count
    }
  case "dock-check": try MissionControl().diagnostics(&report)
  case "inventory":
    let reader = try SpaceReader()
    let map = try reader.map()
    report["active"] = map.current
    report["desktops"] = map.ids
    let rows =
      CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID)
      as? [[String: Any]] ?? []
    var counts = [String: Int]()
    for row in rows where (row[kCGWindowLayer as String] as? Int) == 0 {
      guard let id = row[kCGWindowNumber as String] as? CGWindowID else { continue }
      let memberships = try reader.membership(id).sorted()
      let visual = (row[kCGWindowAlpha as String] as? Double ?? 0) > 0
      counts["\(memberships) visibleAlpha=\(visual)", default: 0] += 1
    }
    report["counts"] = counts
  case "codex":
    report["host"] = hostInfo()
    try exerciseCodex(&report)
  case "combined", "codex-correction":
    report["host"] = hostInfo()
    _ = try Fixtures.load()
    report["desktopAttempted"] = true
    let correctOnly = CommandLine.arguments[1] == "codex-correction"
    try desktopRun(&report, enter: !correctOnly) { control, target, log in
      log["desktopReached"] = !correctOnly
      try exerciseCodex(&log, target: target, placement: control, correctOnly: correctOnly)
    }
  case "spaces":
    report["desktopAttempted"] = true
    try desktopRun(&report, test: exerciseWindows)
  case "correction":
    report["desktopAttempted"] = true
    try desktopRun(&report, enter: false, test: exerciseCorrection)

  default: throw Blocked("Unknown command")
  }
} catch {
  failure = 2
  report["blocked"] = String(describing: error)
}
let mode = CommandLine.arguments.dropFirst().first ?? "preflight"
if mode == "codex-correction" {
  if report["verifiedCorrection"] as? Bool != true
    || report["remainingMappedTestWindows"] as? Int != 0
    || report["mappedWindowsMissing"] as? Int != 0 || report["mappedWindowsChanged"] as? Int != 0
  {
    failure = 2
  }
}
if ["codex", "combined"].contains(mode) {
  let checks = report["originalWindowChecks"] as? [String]
  if report["targetedPair"] as? String != "passed"
    || report["originalWindowsRestored"] as? Bool != true
    || report["originalAcrossSpacesMissing"] as? Int != 0
    || report["originalAcrossSpacesChanged"] as? Int != 0
    || report["remainingTestRecords"] as? Int != 0
    || report["axStateRestored"] as? Bool == false
    || checks?.allSatisfy({ $0 == "same" }) != true
  {
    failure = 2
    report["codexRecovery"] = "Keep existing chats in place. Inspect them manually before retrying."
  }
}
if ["spaces", "combined", "correction", "codex-correction"].contains(mode) {
  if report["restoredOriginalDesktopSet"] as? Bool != true
    || report["preexistingFramesChanged"] as? Int != 0
    || report["preexistingFramesMissing"] as? Int != 0
  {
    failure = 2
  }
  if failure != 0, report["desktopAttempted"] as? Bool == true {
    if report["desktopReached"] as? Bool != true {
      report["desktopRecoveryChoices"] = ["Retry", "Open here once", "Cancel"]
    }
    report["usedCurrentDesktopFallback"] = false
  }
}
report["mode"] = mode
report["outcome"] = failure == 0 ? "passed" : (report["blocked"] != nil ? "blocked" : "unverified")
report["recordedAt"] = ISO8601DateFormatter().string(from: Date())
let json = try JSONSerialization.data(
  withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
print(String(decoding: json, as: UTF8.self))
exit(failure)
