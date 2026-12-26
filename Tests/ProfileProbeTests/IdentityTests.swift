import XCTest

@testable import ProfileProbe

final class IdentityTests: XCTestCase {
  func testStrictIdentity() {
    let id = UUID()
    XCTAssertEqual(threadID("codex://threads/" + id.uuidString), id)
    for bad in [
      "CS", "codex://threads/new", "https://threads/", "codex://other/", "codex://user@threads/",
    ] {
      XCTAssertNil(threadID(bad + id.uuidString))
    }
    for suffix in ["?action=anything", "#fragment", "/", "/child"] {
      XCTAssertNil(threadID("codex://threads/" + id.uuidString + suffix))
    }
  }

  func testIncompleteOrAmbiguousDocumentScanCannotProveIdentity() {
    var result = SidebarResult()
    let id = UUID()
    result.document = id
    result.webAreas = 1
    XCTAssertNil(result.focusedDocument)
    result.complete = true
    XCTAssertEqual(result.focusedDocument, id)
    result.webAreas = 2
    XCTAssertNil(result.focusedDocument)
  }
}
