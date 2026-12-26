import AppKit

// Keep the safety decisions independent from AX so denial, ambiguity and
// rearrangement can be tested without changing system settings.
struct Checks {
  // Only for windows owned by the probe. A slot is independent of title and focus.
  static func reconcile<Window>(
    slots: Range<Int>, windows: inout [Int: Window], create: (Int) throws -> Window
  ) rethrows {
    for slot in slots where windows[slot] == nil {
      windows[slot] = try create(slot)
    }
  }

  static func verifyPlacement(target: UInt64, active: UInt64, membership: Set<UInt64>) throws {
    guard active == target else { throw Blocked("Active desktop changed after launch") }
    guard membership == [target] else {
      throw Blocked("Cannot verify exclusive window membership on the requested desktop")
    }
  }

  static func mayCreate(access: Bool, map: DesktopMap, displays: Int) throws {
    guard access else { throw Blocked("Missing Accessibility permission") }
    guard displays == 1, map.regular.contains(map.current), map.regular.count < 16 else {
      throw Blocked("Desktop unavailable. Ask before using the current desktop.")
    }
  }

  static func canRemove(_ id: UInt64, initial: DesktopMap, now: DesktopMap) -> Bool {
    now.current == initial.current && now.current != id && !initial.ids.contains(id)
      && now.regular.contains(id) && Set(now.ids) == Set(initial.ids + [id])
      && now.ids.count == initial.ids.count + 1
  }

  static func freshWindow(
    _ id: CGWindowID, preexisting: Set<CGWindowID>, opened: Set<CGWindowID>,
    focused: CGWindowID, candidates: Int
  ) -> Bool {
    id > 0 && id == focused && !preexisting.contains(id) && !opened.contains(id) && candidates == 1
  }

  static func onlyFixtures(
    visible: Set<CGWindowID>, protected: Set<CGWindowID>, created: Set<CGWindowID>
  ) -> Bool {
    created.isDisjoint(with: protected) && visible.subtracting(protected) == created
  }

  static func unchanged(
    _ before: [CGWindowID: SpaceReader.Observation],
    _ after: [CGWindowID: SpaceReader.Observation]
  ) -> (changed: Int, missing: Int) {
    var changed = 0
    var missing = 0
    for (id, old) in before {
      guard let new = after[id] else {
        missing += 1
        continue
      }
      if old.spaces != new.spaces || !approximatelyEqual(old.frame, new.frame) { changed += 1 }
    }
    return (changed, missing)
  }
}
