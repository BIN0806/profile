import AppKit
import XCTest

@testable import ProfileProbe

final class ControlsTests: XCTestCase {
  let initial = DesktopMap(ids: [1, 9], regular: [1, 9], current: 9)

  func testLaunchReusesWindowsAndRecreatesOnlyTheMissingSlot() {
    var windows = [Int: Int]()
    var next = 100
    func launch() {
      Checks.reconcile(slots: 0..<2, windows: &windows) { _ in
        next += 1
        return next
      }
    }
    launch()
    launch()
    XCTAssertEqual(windows, [0: 101, 1: 102])
    windows.removeValue(forKey: 0)
    launch()
    XCTAssertEqual(windows, [0: 103, 1: 102])
  }

  func testActiveDesktopAndWindowMembershipMustBothAgree() {
    XCTAssertNoThrow(try Checks.verifyPlacement(target: 4, active: 4, membership: [4]))
    XCTAssertThrowsError(try Checks.verifyPlacement(target: 4, active: 9, membership: [4]))
    for membership: Set<UInt64> in [[], [9], [4, 9]] {
      XCTAssertThrowsError(try Checks.verifyPlacement(target: 4, active: 4, membership: membership))
    }
  }

  func testUnavailableSpaceCannotFallThroughToCurrentDesktop() {
    XCTAssertThrowsError(try initial.index(for: 30, buttonCount: 2))
    let fullScreen = DesktopMap(ids: [1, 9], regular: [1], current: 9)
    XCTAssertThrowsError(try Checks.mayCreate(access: true, map: fullScreen, displays: 1))
  }

  func testAccessDenied() {
    XCTAssertThrowsError(try Checks.mayCreate(access: false, map: initial, displays: 1))
    XCTAssertThrowsError(try Checks.mayCreate(access: true, map: initial, displays: 2))
    XCTAssertNoThrow(try Checks.mayCreate(access: true, map: initial, displays: 1))
  }

  func testNoRoom() {
    let full = DesktopMap(ids: Array(1...16), regular: Set(1...16), current: 1)
    XCTAssertThrowsError(try Checks.mayCreate(access: true, map: full, displays: 1))
  }

  func testRecoverByIDAfterReorder() throws {
    let before = DesktopMap(ids: [1, 9, 30], regular: [1, 9, 30], current: 9)
    let target = try before.added(since: initial)
    XCTAssertEqual(target, 30)
    let after = DesktopMap(ids: [30, 9, 1], regular: before.regular, current: 9)
    XCTAssertEqual(try after.index(for: target, buttonCount: 3), 0)
    XCTAssertThrowsError(try after.index(for: target, buttonCount: 4))
  }

  func testMultipleAdditionsOrConcurrentChanges() {
    for now in [
      DesktopMap(ids: [1, 9, 20, 21], regular: [1, 9, 20, 21], current: 9),
      DesktopMap(ids: [1, 9, 20], regular: [1, 9], current: 9),
      DesktopMap(ids: [1, 20], regular: [1, 20], current: 1),
      DesktopMap(ids: [9, 1, 20], regular: [1, 9, 20], current: 9),
    ] {
      XCTAssertThrowsError(try now.added(since: initial))
    }
  }

  func testCleanupRequiresNewInactiveDesktopAndKnownStartingSet() {
    let now = DesktopMap(ids: [1, 9, 20], regular: [1, 9, 20], current: 9)
    XCTAssertTrue(Checks.canRemove(20, initial: initial, now: now))
    XCTAssertFalse(Checks.canRemove(1, initial: initial, now: now))
    XCTAssertFalse(Checks.canRemove(9, initial: initial, now: now))
    let wrong = DesktopMap(ids: now.ids, regular: now.regular, current: 20)
    XCTAssertFalse(Checks.canRemove(20, initial: initial, now: wrong))
    let extra = DesktopMap(ids: [1, 9, 20, 31], regular: [1, 9, 20, 31], current: 9)
    XCTAssertFalse(Checks.canRemove(20, initial: initial, now: extra))
  }

  func testHiddenOrAmbiguousWindowNeverCountsAsNew() {
    XCTAssertFalse(Checks.freshWindow(4, preexisting: [4], opened: [], focused: 4, candidates: 1))
    XCTAssertFalse(Checks.freshWindow(4, preexisting: [], opened: [4], focused: 4, candidates: 1))
    XCTAssertFalse(Checks.freshWindow(4, preexisting: [], opened: [], focused: 4, candidates: 2))
    XCTAssertFalse(Checks.freshWindow(4, preexisting: [], opened: [], focused: 5, candidates: 1))
    XCTAssertTrue(Checks.freshWindow(4, preexisting: [7], opened: [1], focused: 4, candidates: 1))
  }

  func testCrossSpaceInventory() {
    XCTAssertTrue(Checks.onlyFixtures(visible: [9, 6], protected: [6, 7], created: [9]))
    XCTAssertFalse(Checks.onlyFixtures(visible: [9, 6, 8], protected: [6, 7], created: [9]))
    XCTAssertFalse(Checks.onlyFixtures(visible: [6], protected: [6, 7], created: [9]))
    XCTAssertFalse(Checks.onlyFixtures(visible: [6], protected: [6, 7], created: [6]))
  }

  func testDistinctIDsInExactRequestedWindows() {
    let a = UUID()
    let b = UUID()
    let desired: [CGWindowID: UUID] = [1: a, 2: b]
    XCTAssertTrue(provesPair(expected: [a, b], requested: desired, observed: desired))
    for bad: [CGWindowID: UUID] in [[1: b, 2: a], [1: a, 2: a], [1: a], [:], [1: a, 2: b, 3: b]] {
      XCTAssertFalse(provesPair(expected: [a, b], requested: desired, observed: bad))
    }
    XCTAssertFalse(provesPair(expected: [a], requested: [1: a, 2: a], observed: [1: a, 2: a]))
  }

  func testFrameGeometryExcludesMenuAndDock() {
    let bounds = CGRect(x: 0, y: 64, width: 1728, height: 1021)
    let rects = splitFrames(visible: bounds, screenHeight: 1117)
    XCTAssertEqual(rects.count, 2)
    XCTAssertEqual(rects.first?.minY, 44)
    XCTAssertFalse(rects[0].intersects(rects[1]))
    XCTAssertTrue(rects.allSatisfy { $0.maxY < 1117 - 64 && $0.maxX < 1728 })
  }

  func testIndependentFrameAndDesktopChecks() {
    let old = SpaceReader.Observation(
      frame: CGRect(x: 0, y: 0, width: 400, height: 300), spaces: [1])
    let moved = SpaceReader.Observation(frame: old.frame, spaces: [9])
    let delta = Checks.unchanged([1: old, 2: old, 3: old], [1: moved, 3: old])
    XCTAssertEqual(delta.changed, 1)
    XCTAssertEqual(delta.missing, 1)
  }
}
