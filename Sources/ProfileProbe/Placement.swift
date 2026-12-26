import AppKit

/// All experimental Space mutation lives here. The normal launch policy only sees
/// an ID, its verified origin, and the disposable target created by this run.
protocol DesktopPlacement {
  func transfer(_ id: CGWindowID, to target: UInt64) throws
}

struct MacSpacePlacement: DesktopPlacement {
  let reader: SpaceReader
  func transfer(_ id: CGWindowID, to target: UInt64) throws {
    if #available(macOS 27, *) {
      typealias Move = @convention(c) (Int32, CFArray, UInt64) -> Void
      let move = try SpaceReader.resolve(["SLSMoveWindowsToManagedSpace"], as: Move.self)
      move(reader.connection, [NSNumber(value: id)] as CFArray, target)
      // This interface has no return code. Verify the real destination before proceeding.
      try waitFor("Direct Space transfer did not change window membership", timeout: 2) {
        try reader.membership(id) == [target]
      }
      return
    }
    typealias Compatibility = @convention(c) (Int32, UInt64, Int32) -> Int32
    typealias Assign =
      @convention(c) (Int32, UnsafeMutablePointer<CGWindowID>, Int32, Int32) -> Int32
    let compatibility = try SpaceReader.resolve(["SLSSpaceSetCompatID"], as: Compatibility.self)
    let assign = try SpaceReader.resolve(["SLSSetWindowListWorkspace"], as: Assign.self)
    // A transient compatibility identifier is only permitted on a newly created
    // lab Space. This follows the approach used by Hammerspoon's hs.spaces.
    let token = Int32.random(in: 0x4000_0000...0x6fff_ffff)
    var handle = id
    guard compatibility(reader.connection, target, token) == 0 else {
      throw Blocked("Space assignment unavailable")
    }
    let result = assign(reader.connection, &handle, 1, token)
    guard compatibility(reader.connection, target, 0) == 0 else {
      throw Blocked("Temporary desktop token cleanup failed")
    }
    guard result == 0 else { throw Blocked("Window assignment failed") }
  }
}

struct PlacementPolicy {
  static func correct(
    using platform: DesktopPlacement, window: CGWindowID,
    old: Set<CGWindowID>, verified: Bool, temporary: UInt64?, target: UInt64,
    original: DesktopMap, now: DesktopMap, membership: Set<UInt64>
  ) throws -> Bool {
    guard verified, window > 0, !old.contains(window), temporary == target,
      !original.ids.contains(target), now.regular.contains(target),
      Set(original.ids + [target]) == Set(now.ids),
      now.current == original.current || now.current == target,
      membership.count == 1, let source = membership.first, now.regular.contains(source)
    else {
      throw Blocked("Could not prove window ownership or desktop identity")
    }
    if source == target { return false }
    guard original.regular.contains(source) else { throw Blocked("Unexpected source desktop") }
    try platform.transfer(window, to: target)
    return true
  }
}

extension MissionControl {
  func correct(
    _ id: CGWindowID, protected: Set<CGWindowID>, target: UInt64,
    validate: () throws -> Bool
  ) throws -> Bool {
    let current = try reader.map()
    let spaces = try reader.membership(id)
    let moved = try PlacementPolicy.correct(
      using: MacSpacePlacement(reader: reader),
      window: id, old: protected, verified: validate(), temporary: created, target: target,
      original: original, now: current, membership: spaces)
    try waitFor("Moved window was not observed on the requested desktop", timeout: 2) {
      try self.reader.membership(id) == [target]
    }
    if try reader.map().current != target { try go(target) }
    pause(0.65)
    try Checks.verifyPlacement(
      target: target, active: reader.map().current, membership: reader.membership(id))
    return moved
  }
}

func exerciseCorrection(_ mc: MissionControl, _ target: UInt64, _ log: inout [String: Any]) throws {
  try mc.go(mc.original.current)
  let before = try mc.reader.existingFrames()
  let window = NSWindow(
    contentRect: CGRect(x: 80, y: 120, width: 410, height: 265),
    styleMask: [.titled, .closable], backing: .buffered, defer: false)
  window.title = "Profile · placement test"
  window.isReleasedWhenClosed = false
  defer {
    window.close()
    pause(0.35)
  }
  window.orderFrontRegardless()
  pause(0.4)
  guard window.windowNumber > 0 else { throw Blocked("No window handle") }
  let id = CGWindowID(window.windowNumber)
  let source = try mc.reader.membership(id)
  log["sourceMembership"] = source.sorted()
  guard source == [mc.original.current] else { throw Blocked("Unexpected origin") }
  let moved = try mc.correct(id, protected: Set(before.keys), target: target) {
    window.windowNumber == Int(id) && window.isVisible
  }
  log["corrected"] = moved
  log["actualMembership"] = try mc.reader.membership(id).sorted()
  guard moved, window.isOnActiveSpace else { throw Blocked("AppKit did not confirm placement") }
  let again = try mc.correct(id, protected: Set(before.keys), target: target) {
    window.windowNumber == Int(id) && window.isVisible
  }
  guard !again else { throw Blocked("Window moved twice") }
  log["secondMoveSkipped"] = true
}
