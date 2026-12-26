import AppKit
import XCTest

@testable import ProfileProbe

final class RuntimeTests: XCTestCase {
  func testDisplayRoundTripAndAdaptation() throws {
    let laptop = CGRect(x: 0, y: 25, width: 1440, height: 900)
    let ext = CGRect(x: -1920, y: 25, width: 1920, height: 1080)
    let pair = Geometry(displays: [laptop, ext])
    let single = Geometry(displays: [laptop])
    let rect = CGRect(x: -960, y: 25, width: 960, height: 540)
    let frame = try XCTUnwrap(pair.capture(rect))
    let saved = [pair.key: frame, single.key: [0, 0, 0, 1, 1]]
    XCTAssertEqual(pair.resolve("full", frames: saved), rect)
    XCTAssertEqual(single.resolve("auto", frames: saved), laptop)
    XCTAssertEqual(
      single.resolve("auto", frames: [pair.key: frame]),
      CGRect(x: 720, y: 25, width: 720, height: 450))
    XCTAssertNil(single.capture(rect))
  }
  func testVisibleBoundsAndNearestLayout() throws {
    let visible = CGRect(x: 0, y: 20, width: 1280, height: 800)
    let g = Geometry(displays: [visible])
    let rect = try XCTUnwrap(
      g.resolve(
        "auto", frames: ["1300x800@0,20": [0, -1, 0, 0.5, 1], "800x400@0,20": [0, 0, 0, 1, 1]]))
    XCTAssertEqual(rect, CGRect(x: 0, y: 20, width: 640, height: 800))
    XCTAssertNil(g.resolve("auto", frames: [g.key: [0, 1, 0, Double.nan, 1]]))
  }
  func link(_ kind: String, _ target: String) throws -> URL {
    try obsidianReference(
      RuntimeItem(
        id: "abc", kind: kind, target: target, layout: "auto", reuse: "ask", frames: nil,
        browser: nil))
  }
  func testVaultURIAllowlist() throws {
    let url = try link(
      "note", "obsidian://open?vault=School&file=CS%2FNotes.md&append=oops&paneType=tab")
    XCTAssertEqual(
      url.absoluteString, "obsidian://open?vault=School&file=CS/Notes.md&paneType=window")
    XCTAssertEqual(try link("workspace", "School/Math & CS").host, "profile-workspace")
    XCTAssertThrowsError(try link("note", "School/../file"))
    XCTAssertThrowsError(try link("workspace", "obsidian://new?vault=School"))
  }
  func testProtectedChatNeverNeedsHost() throws {
    let body: [String: Any] = [
      "desktop": false, "action": "launch", "bindings": [String: Any](), "approved": "s",
      "items": [
        [
          "id": "s", "kind": "codex", "target": "codex://threads/invalid", "layout": "left",
          "reuse": "move",
        ]
      ],
    ]
    let decoded = try JSONDecoder().decode(
      RuntimeRequest.self, from: JSONSerialization.data(withJSONObject: body))
    XCTAssertEqual(decoded.items.first?.kind, "codex")
    XCTAssertNil(decoded.browserLayout)
  }
}
