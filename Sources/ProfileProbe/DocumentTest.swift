import AppKit

func documentTest(_ report: inout [String: Any]) throws {
  guard AXIsProcessTrusted() else { throw Blocked("Enable Accessibility before the test.") }
  let reader = try SpaceReader()
  let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(
    ".build/profile-lab." + UUID().uuidString)
  try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
  let docs = [
    root.appendingPathComponent("Profile-test.txt"),
    root.appendingPathComponent("Profile-folder", isDirectory: true),
  ]
  try "Profile disposable layout test".write(to: docs[0], atomically: true, encoding: .utf8)
  try FileManager.default.createDirectory(at: docs[1], withIntermediateDirectories: false)
  let original = try reader.existingFrames()
  let old = NSWorkspace.shared.frontmostApplication
  let apps = ["com.apple.TextEdit", "com.apple.finder"]
  let before = try apps.map { name -> Set<CGWindowID> in
    guard let host = try? application(name) else { return [] }
    return Set(try reader.existingFrames(owner: host.processIdentifier).keys)
  }
  func close(_ index: Int) throws {
    guard let host = try? application(apps[index]) else { return }
    for (number, w) in nativeWindows(host, reader: reader)
    where !before[index].contains(number) && linkedDocument(w, docs[index], index == 1) {
      guard let btn: AXUIElement = attribute(w, "AXCloseButton"),
        attribute(w, "AXEdited") as Bool? != true
      else { throw Blocked("Test window could not be closed safely.") }
      try press(btn)
      try waitFor("Test window remained open") {
        nativeWindows(host, reader: reader)[number] == nil
      }
    }
  }
  defer {
    do {
      try close(0)
      try close(1)
      if apps.contains(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "") {
        old?.activate(options: [])
      }
      for folder in [docs[1], root] {
        let hidden = folder.appendingPathComponent(".DS_Store")
        if FileManager.default.fileExists(atPath: hidden.path) {
          try FileManager.default.removeItem(at: hidden)
        }
      }
      if try String(contentsOf: docs[0], encoding: .utf8) == "Profile disposable layout test",
        try FileManager.default.contentsOfDirectory(atPath: docs[1].path).isEmpty
      {
        try FileManager.default.removeItem(at: docs[0])
        try FileManager.default.removeItem(at: docs[1])
        if try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty {
          try FileManager.default.removeItem(at: root)
        }
      }
      report["testFolderRemoved"] = !FileManager.default.fileExists(atPath: root.path)
      let check = Checks.unchanged(original, try reader.existingFrames())
      report["oldFramesChanged"] = check.changed
      report["oldFramesMissing"] = check.missing
    } catch { report["testFolderRemoved"] = false }
  }
  guard
    NSWorkspace.shared.urlForApplication(toOpen: docs[0]).flatMap({
      Bundle(url: $0)?.bundleIdentifier
    }) == apps[0]
  else { throw Blocked("Default plain-text handler is not TextEdit.") }
  let ids = [UUID().uuidString, UUID().uuidString]
  var items: [[String: Any]] = (0...1).map { (i: Int) -> [String: Any] in
    [
      "id": ids[i], "kind": i == 0 ? "file" : "folder", "target": docs[i].path,
      "layout": i == 0 ? "left" : "right", "reuse": "ask",
    ]
  }
  var bindings = [String: Any]()
  func cycle(_ action: String, _ stage: String) throws -> [UInt32] {
    let input: [String: Any] = [
      "action": action, "items": items, "desktop": false, "bindings": bindings,
    ]
    var result = [String: Any]()
    try runtime(&result, data: JSONSerialization.data(withJSONObject: input))
    guard let rows = result["rows"] as? [[String: Any]], rows.count == 2 else {
      throw Blocked("No results.")
    }
    report[stage] = rows.map { $0["message"] as? String ?? "unknown" }
    if let detail = rows.last?["folderCheck"] { report["folder" + stage] = detail }
    guard rows.allSatisfy({ $0["state"] as? String == "ready" }) else {
      throw Blocked("One of the window checks failed.")
    }
    var nums = [UInt32]()
    for i in rows.indices {
      if action == "capture", let key = result["display"] as? String,
        let frame = rows[i]["frame"] as? [Double]
      {
        items[i]["frames"] = [key: frame]
        items[i]["layout"] = "auto"
      } else if let binding = rows[i]["binding"] as? [String: Any],
        let number = binding["number"] as? UInt32
      {
        bindings[ids[i]] = binding
        nums.append(number)
      }
    }
    return nums
  }
  let first = try cycle("launch", "first")
  guard first.count == 2, try cycle("launch", "repeat") == first else {
    throw Blocked("Repeated launch changed identity.")
  }
  _ = try cycle("capture", "capture")
  try close(0)
  let repaired = try cycle("launch", "repair")
  guard repaired.count == 2, repaired[1] == first[1] else {
    throw Blocked("Wrong window reopened.")
  }
  try close(0)
  try close(1)
  bindings.removeAll()
  let final = try cycle("launch", "cold")
  guard final.count == 2 else { throw Blocked("Cannot verify relaunch.") }
  report["verifiedCycle"] = true
}
