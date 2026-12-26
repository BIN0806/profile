import AppKit
import XCTest

@testable import ProfileProbe

private final class RecordingPlacement: DesktopPlacement {
  var calls: [CGWindowID] = []
  func transfer(_ id: CGWindowID, to target: UInt64) throws { calls.append(id) }
}

final class RecoveryTests: XCTestCase {
  func testLinkedChatUsesTheReturnedIDRegardlessOfMatchingNames() {
    let first = LocalChat(id: UUID(), title: "Study", activity: "idle")
    let second = LocalChat(id: UUID(), title: "Study", activity: "unknown")
    let link = "codex://threads/" + second.id.uuidString
    let pending = ["left": first, "right": second]
    XCTAssertEqual(ChatIdentity.verified(link, candidates: pending), "right")
    XCTAssertNil(ChatIdentity.verified(link + "?wrong", candidates: pending))
    XCTAssertNil(ChatIdentity.verified(link, candidates: ["left": first]))
    XCTAssertNil(ChatIdentity.verified(link, candidates: ["a": second, "b": second]))
  }
  func testExistingOrUnfocusedChatsCannotReceiveInput() {
    func allowed(
      _ window: CGWindowID, _ front: CGWindowID?, active: Bool = true, known: Bool = true,
      draft: String = "\n"
    ) -> Bool {
      ChatIdentity.canSelect(
        window: window, original: [20], focused: front, appActive: active, verifiedControl: known,
        hasInput: ChatIdentity.hasDraft(draft))
    }
    XCTAssertTrue(allowed(21, 21))
    XCTAssertFalse(allowed(20, 20))
    XCTAssertFalse(allowed(21, 20))
    XCTAssertFalse(allowed(21, nil))
    XCTAssertFalse(allowed(21, 21, active: false))
    XCTAssertFalse(allowed(21, 21, known: false))
    XCTAssertFalse(allowed(21, 21, draft: " Draft\n"))
  }
  func testScopedConsentDoesNotPermitMovingAnotherApp() {
    let request = RuntimeRequest(
      action: "launch", desktop: true, space: nil, items: [], browserLayout: nil,
      browserFrames: nil, chats: nil, selection: nil, contents: nil, bindings: [:], approved: nil,
      allowOnce: ["chat"])
    func target(_ key: String, _ kind: String) -> RuntimeItem {
      RuntimeItem(
        id: key, kind: kind, target: "example", layout: "left", reuse: "ask", frames: nil,
        browser: nil)
    }
    XCTAssertTrue(request.allowed(target("chat", "codex")))
    XCTAssertFalse(request.allowed(target("file", "note")))
    XCTAssertFalse(request.allowed(target("chat", "app")))
    XCTAssertFalse(request.allowed(target("chat", "chrome")))
  }
  func testBusySignalAlwaysWins() {
    for second: ActivitySignal in [.unknown, .idle, .active] {
      XCTAssertEqual(
        ReuseDecision.evaluate(server: .active, accessibility: second, sameConversation: true),
        .protectBusy)
      XCTAssertEqual(
        ReuseDecision.evaluate(server: second, accessibility: .active, sameConversation: false),
        .protectBusy)
    }
  }
  func testUnknownRequiresInspectionAndIdleNeverPermitsReplacement() {
    for state: ActivitySignal in [.unknown, .idle] {
      XCTAssertEqual(
        ReuseDecision.evaluate(server: state, accessibility: .unknown, sameConversation: true),
        .protectUnknown)
      XCTAssertEqual(
        ReuseDecision.evaluate(server: .unknown, accessibility: state, sameConversation: false),
        .protectUnknown)
    }
    XCTAssertEqual(
      ReuseDecision.evaluate(server: .idle, accessibility: .idle, sameConversation: false),
      .askBeforeChanging)
    XCTAssertEqual(
      ReuseDecision.evaluate(server: .idle, accessibility: .idle, sameConversation: true),
      .verifiedIdleMatch)
  }
  func testPlatformReceivesOnlyVerifiedFreshWindows() throws {
    let recorder = RecordingPlacement()
    let before = DesktopMap(ids: [1, 2], regular: [1, 2], current: 1)
    let after = DesktopMap(ids: [1, 2, 3], regular: [1, 2, 3], current: 1)
    func attempt(_ id: CGWindowID, _ spaces: Set<UInt64>, verified: Bool = true, target: UInt64 = 3)
      throws -> Bool
    {
      try PlacementPolicy.correct(
        using: recorder, window: id, old: [22], verified: verified, temporary: 3,
        target: target, original: before, now: after, membership: spaces)
    }
    XCTAssertThrowsError(try attempt(22, [1]))
    XCTAssertThrowsError(try attempt(8, [1], verified: false))
    XCTAssertThrowsError(try attempt(8, [1], target: 2))
    XCTAssertThrowsError(try attempt(8, [1, 2]))
    XCTAssertThrowsError(try attempt(8, []))
    XCTAssertTrue(recorder.calls.isEmpty)
    XCTAssertTrue(try attempt(8, [1]))
    XCTAssertFalse(try attempt(8, [3]))
    XCTAssertEqual(recorder.calls, [8])
  }
  func testFixtureRequiresOneMessageAndReplyAndNoConflictingID() {
    let id = UUID()
    var scan = SidebarResult()
    scan.complete = true
    scan.webAreas = 1
    scan.seenIDs.insert(id)
    XCTAssertNil(scan.bodyID)
    scan.answerVisible = true
    XCTAssertEqual(scan.bodyID, id)
    scan.document = UUID()
    XCTAssertNil(scan.bodyID)
    scan.document = nil
    scan.seenIDs.insert(UUID())
    XCTAssertNil(scan.bodyID)
  }
}
