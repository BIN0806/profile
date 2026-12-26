import AppKit

enum ActivitySignal: String { case active, idle, unknown }
enum ReuseDecision: String {
  case protectBusy, protectUnknown, askBeforeChanging, verifiedIdleMatch
  static func evaluate(
    server: ActivitySignal, accessibility: ActivitySignal,
    sameConversation: Bool
  ) -> Self {
    if server == .active || accessibility == .active { return .protectBusy }
    if server != .idle || accessibility != .idle { return .protectUnknown }
    return sameConversation ? .verifiedIdleMatch : .askBeforeChanging
  }
}

// The server bridge supplies only one redacted signal per lab ID. Its output can
// never authorize existing-window automation, even if malformed or out of date.
func labActivity(_ index: Int) -> ActivitySignal {
  guard let lab = ProcessInfo.processInfo.environment["PROFILE_LAB"], lab.hasPrefix("profile-lab."),
    !lab.contains("/")
  else { return .unknown }
  let task = Process()
  task.executableURL = URL(fileURLWithPath: "/usr/bin/env")
  task.arguments = ["python3", "Tools/activity.py", ".build/" + lab]
  let out = Pipe()
  task.standardOutput = out
  task.standardError = FileHandle.nullDevice
  do { try task.run() } catch { return .unknown }
  let deadline = ProcessInfo.processInfo.systemUptime + 3
  while task.isRunning && ProcessInfo.processInfo.systemUptime < deadline { pause(0.04) }
  if task.isRunning {
    task.terminate()
    return .unknown
  }
  guard task.terminationStatus == 0,
    let list = try? JSONDecoder().decode(
      [String].self, from: out.fileHandleForReading.readDataToEndOfFile()), list.count == 2,
    list.indices.contains(index)
  else { return .unknown }
  return ActivitySignal(rawValue: list[index]) ?? .unknown
}

// Only try the documented shortcut inside a fresh fixture window. Never read or
// overwrite existing clipboard contents. A nonempty clipboard skips the experiment.
func copyTestLink(
  host: NSRunningApplication, fixtures: Fixtures, focused: () throws -> Bool,
  log: inout [String: Any]
) throws -> UUID? {
  let paste = NSPasteboard.general
  guard paste.types?.isEmpty != false else {
    log["linkCheck"] = "Clipboard in use. Skipped."
    return nil
  }
  guard NSWorkspace.shared.frontmostApplication?.processIdentifier == host.processIdentifier,
    try focused(), let down = CGEvent(keyboardEventSource: nil, virtualKey: 37, keyDown: true),
    let up = CGEvent(keyboardEventSource: nil, virtualKey: 37, keyDown: false)
  else { return nil }
  let old = paste.changeCount
  guard paste.types?.isEmpty != false else { return nil }
  for event in [down, up] {
    event.flags = [.maskCommand, .maskAlternate]
    event.postToPid(host.processIdentifier)
  }
  pause(0.35)
  let copied = paste.changeCount
  guard copied != old, try focused(), let link = paste.string(forType: .string),
    let id = threadID(link), fixtures.entries.contains(where: { $0.id == id })
  else {
    log["linkCheck"] = "No verified fixture link"
    return nil
  }
  if paste.changeCount == copied { paste.clearContents() }
  log["linkCheck"] = "verified fixture UUID"
  return id
}
