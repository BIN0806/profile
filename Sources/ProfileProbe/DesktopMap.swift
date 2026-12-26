import AppKit
import Darwin

struct DesktopMap {
  let ids: [UInt64]
  let regular: Set<UInt64>
  let current: UInt64

  func added(since previous: DesktopMap) throws -> UInt64 {
    let additions = Set(ids).subtracting(previous.ids)
    guard additions.count == 1, let added = additions.first, regular.contains(added),
      ids.filter({ $0 != added }) == previous.ids, current == previous.current
    else { throw Blocked("Could not safely identify one new desktop") }
    return added
  }

  func index(for id: UInt64, buttonCount: Int) throws -> Int {
    guard ids.count == buttonCount, Set(ids).count == ids.count,
      regular.contains(id), let index = ids.firstIndex(of: id)
    else { throw Blocked("Desktop map does not match Mission Control") }
    return index
  }
}

// Experimental, read-only macOS interface. No private Space mutation calls.
// Refuse actions if the OS does not expose the expected single-display map.
struct SpaceReader {
  typealias Connection = @convention(c) () -> Int32
  typealias CopyDisplays = @convention(c) (Int32) -> Unmanaged<CFArray>?
  typealias CopySpaces = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?
  typealias WindowNumber = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
  static let library = dlopen(
    "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
  static func resolve<T>(_ names: [String], as type: T.Type) throws -> T {
    for name in names {
      if let fn = dlsym(library, name) ?? dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) {
        return unsafeBitCast(fn, to: T.self)
      }
    }
    throw Blocked("Unsupported macOS symbol " + names[0])
  }

  let connection: Int32
  let copyDisplays: CopyDisplays
  let copySpaces: CopySpaces

  init() throws {
    connection = try Self.resolve(
      ["CGSMainConnectionID", "SLSMainConnectionID"], as: Connection.self)()
    copyDisplays = try Self.resolve(
      ["CGSCopyManagedDisplaySpaces", "SLSCopyManagedDisplaySpaces"], as: CopyDisplays.self)
    copySpaces = try Self.resolve(
      ["CGSCopySpacesForWindows", "SLSCopySpacesForWindows"], as: CopySpaces.self)
  }

  func map() throws -> DesktopMap {
    guard NSScreen.screens.count == 1,
      let all = copyDisplays(connection)?.takeRetainedValue() as? [[String: Any]],
      all.count == 1, let display = all.first, let spaces = display["Spaces"] as? [[String: Any]],
      let active = display["Current Space"] as? [String: Any],
      let current = active["ManagedSpaceID"] as? NSNumber
    else { throw Blocked("Need a readable, single-display desktop map") }
    var ids = [UInt64]()
    var regular = Set<UInt64>()
    for record in spaces {
      guard let id = record["ManagedSpaceID"] as? NSNumber, let type = record["type"] as? Int else {
        throw Blocked("Unexpected Space metadata")
      }
      ids.append(id.uint64Value)
      if type == 0 { regular.insert(id.uint64Value) }
    }
    guard Set(ids).count == ids.count, ids.contains(current.uint64Value) else {
      throw Blocked("Inconsistent desktop IDs")
    }
    return DesktopMap(ids: ids, regular: regular, current: current.uint64Value)
  }

  func number(_ window: AXUIElement) throws -> CGWindowID {
    let lookup = try Self.resolve(["_AXUIElementGetWindow"], as: WindowNumber.self)
    var id: CGWindowID = 0
    guard lookup(window, &id) == .success, id > 0 else {
      throw Blocked("Window identity unavailable")
    }
    return id
  }

  func membership(_ window: CGWindowID) throws -> Set<UInt64> {
    guard
      let result = copySpaces(connection, 7, [NSNumber(value: window)] as CFArray)?
        .takeRetainedValue() as? [NSNumber]
    else {
      throw Blocked("Cannot verify window membership")
    }
    return Set(result.map { $0.uint64Value })
  }
}

extension SpaceReader {
  struct Observation {
    let frame: CGRect
    let spaces: Set<UInt64>
  }

  func existingFrames(owner: pid_t? = nil) throws -> [CGWindowID: Observation] {
    guard
      let rows = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID)
        as? [[String: Any]]
    else {
      throw Blocked("Window inventory unavailable")
    }
    var result = [CGWindowID: Observation]()
    for row in rows where (row[kCGWindowLayer as String] as? Int) == 0 {
      if let owner, row[kCGWindowOwnerPID as String] as? pid_t != owner { continue }
      guard let id = row[kCGWindowNumber as String] as? CGWindowID,
        let dict = row[kCGWindowBounds as String] as? NSDictionary,
        let frame = CGRect(dictionaryRepresentation: dict),
        frame.width > 1, frame.height > 1
      else { continue }
      let spaces = try membership(id)
      if owner != nil || !spaces.isEmpty { result[id] = Observation(frame: frame, spaces: spaces) }
    }
    return result
  }
}
