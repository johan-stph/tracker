import Foundation

@main
struct Integration {
  // The external writer is deliberately a separate process, like a Codex session.
  static func externalWrite(_ helper: String, _ arguments: [String]) throws {
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: helper)
    proc.arguments = ["-w", "tracker", "--json"] + arguments
    proc.standardOutput = FileHandle.nullDevice
    try proc.run()
    proc.waitUntilExit()
    precondition(proc.terminationStatus == 0)
  }

  static func testCache(_ store: TrackerStore, helper: String) async throws {
    let w = "tracker"
    var cache = try await store.load(w)
    cache = try await store.load("other", cache: cache)
    precondition(cache[w]?.topics.count == 2 && cache["other"]?.topics.isEmpty == true)
    var checksum = 0
    let lookups = 100000
    let start = DispatchTime.now().uptimeNanoseconds
    for i in 0..<lookups {
      checksum += cache[i.isMultiple(of: 2) ? w : "other"]!.topics.count
    }
    let elapsed = DispatchTime.now().uptimeNanoseconds - start
    precondition(checksum == lookups)
    print("Cached workspace lookup, excluding SwiftUI: \(elapsed / UInt64(lookups)) ns on average")
    let iterations = 50
    let cold = DispatchTime.now().uptimeNanoseconds
    for _ in 0..<iterations { cache = try await store.load(w, cache: cache) }
    print(
      "In-process snapshot refresh: \((DispatchTime.now().uptimeNanoseconds - cold) / UInt64(iterations)) ns on average"
    )
    var events = TrackerStore.databaseEvents().makeAsyncIterator()
    _ = await events.next()
    try externalWrite(helper, ["add", "2", "note", "External edit"])
    let timeout = Task {
      try await Task.sleep(nanoseconds: 5_000_000_000)
      fatalError("Timed out waiting for an external database notification")
    }
    defer { timeout.cancel() }
    guard await events.next() != nil else { throw TrackerFailure("WAL notification unavailable") }
    timeout.cancel()
    let changed = try await store.version()
    precondition(cache.version != changed)
    cache = try await store.load(w, cache: cache)
    precondition(
      cache["other"] == nil && cache[w]?.topics.first?.entries.first?.value == "External edit")
    try await store.change(w, ["context", "2", "note", "Internal edit", ""])
    let unchanged = try await store.version()
    precondition(cache.version == unchanged)
    do {
      try await store.change(w, ["handover", "1", "0", "Stale"])
      preconditionFailure("Accepted stale handover")
    } catch { precondition(error.localizedDescription.contains("handover changed")) }
  }

  static func testMixedBatch(_ executable: URL) throws {
    let topics = [1, 2, 3].map { id in
      ["id": id, "title": "Topic", "revision": 0, "handover": "", "updated_at": ""] as [String: Any]
    }
    let records = [1, 2].map { id in
      [
        "id": id + 10, "topic": id, "assistant": id == 1 ? "codex" : "claude",
        "directory": "/saved", "last_used": "",
      ]
        as [String: Any]
    }
    let raw = try JSONSerialization.data(
      withJSONObject: [
        "workspace": "example", "topics": topics, "conversations": records, "areas": [],
        "items": [],
        "deleted": [], "inbox": [], "archived": [], "edges": [], "handovers": [],
      ] as [String: Any])
    let data = WorkspaceData(try JSONDecoder().decode(Snapshot.self, from: raw))
    let plan = CmuxPlan(
      data: data, executable: executable, assistant: .codex, fallback: "/fresh",
      automatic: true, excludedRecords: [11], defaults: UserDefaults(suiteName: UUID().uuidString)!)
    precondition(plan.tabs.map { $0.session.assistant } == [.codex, .claude, .codex])
    let all = CmuxPlan(
      data: data, executable: executable, assistant: .codex, fallback: "/fresh", automatic: true)
    precondition(all.tabs.map { $0.session.resume } == [11, 12, nil])
    let codexOnly = CmuxPlan(
      data: data, executable: executable, assistant: .codex, fallback: "/fresh")
    precondition(codexOnly.tabs.map(\.savedID) == [11, nil, nil])
    precondition(plan.tabs.map(\.savedID) == [11, 12, nil])
    precondition(plan.tabs.map { $0.session.resume } == [nil, 12, nil])
    precondition(plan.tabs.map { $0.session.directory.path } == ["/fresh", "/saved", "/fresh"])
  }

  static func testAreas(_ store: TrackerStore) async throws {
    let w = "tracker"
    try await store.change(w, ["area", "", "UI"])
    try await store.change(w, ["create", "Settings", "", "1"])
    try await store.change(w, ["create", "Appearance", "3", ""])
    try await store.change(w, ["create", "Contrast", "4", ""])
    let snapshot = try await store.load(w)[w]!
    func outline(_ query: String, _ folded: Set<String>) -> TopicOutline {
      TopicOutline(
        topics: snapshot.topics, areas: snapshot.areas, retired: false, query: query, folded: folded
      )
    }
    precondition(outline("", []).groups[0].rows.map(\.depth) == [0, 1, 2])
    precondition(outline("", ["a1"]).groups[0].rows.isEmpty)
    precondition(outline("", ["t3"]).navigable.map(\.id) == [3, 2])
    let search = outline("contrast", ["a1", "t3"])
    precondition(search.groups.count == 1 && search.groups[0].rows.map(\.id) == [3, 4, 5])
    precondition(search.navigable.map(\.id) == [5])
    try await store.change(w, ["retire", "3"])
    let updated = try await store.load(w)[w]!
    let active = TopicOutline(
      topics: updated.topics, areas: updated.areas, retired: false, query: "", folded: [])
    precondition(active.groups[0].rows.map(\.id) == [4, 5])
    try await store.change(w, ["move", "4", "", ""])
    try await store.change(w, ["removeArea", "1"])
    let final = try await store.load(w)[w]!
    precondition(final.areas.isEmpty && final.topics.first { $0.id == 5 }?.parent == 4)
  }

  static func main() async throws {
    let fm = FileManager.default
    let env = ProcessInfo.processInfo.environment
    guard let root = env["TRACKER_HOME"], root.hasSuffix("/isolated-tracker-test"),
      !fm.fileExists(atPath: root), let helper = env["TEST_HELPER"]
    else {
      throw TrackerFailure("Run mac/test.sh with an isolated home.")
    }
    let store = TrackerStore(executable: URL(fileURLWithPath: helper))
    let w = "tracker"
    try await store.change(w, ["createWorkspace", w])
    let first = try await store.change(w, ["create", "A test topic"])
    precondition(first.id == 1)
    try await store.change(w, ["context", "", "repo", "https://example.org/repo", ""])
    try await store.change(w, ["context", "1", "note", "A local note", ""])
    try await store.change(w, ["rename", "1", "Updated title"])
    try await store.change(w, ["handover", "1", "0", "Handover"])
    try externalWrite(helper, ["add", "1", "note", "Saved directly"])
    let before = try await store.load(w)[w]!
    precondition(before.topics.first?.entries.first?.value == "Saved directly")
    precondition(before.topics.first?.title == "Updated title" && before.shared.count == 1)
    try await store.change(w, ["editItem", "1", "3", "Corrected", "Label"])
    try await store.change(w, ["retireItem", "1", "3"])
    try await store.change(w, ["retireItem", "", "1"])
    try await store.change(w, ["handover", "1", "1", ""])
    let deleted = try await store.load(w)[w]!
    precondition(deleted.deletedShared.first?.scope == "" && deleted.shared.isEmpty)
    precondition(deleted.topics.first?.deleted.first?.value == "Corrected")
    precondition(deleted.topics.first?.handovers.first?.handover == "Handover")
    try await store.change(w, ["restoreItem", "1", "3"])
    try await store.change(w, ["restoreItem", "", "1"])
    try await store.change(w, ["handover", "1", "2", "Handover"])
    let item = try await store.change(
      w, ["capture", "ref", "https://outlook.example/message", "Sample subject"])
    precondition(item.entry?.id == 1)
    try await store.change(w, ["archive", "1"])
    let archived = try await store.load(w)[w]!
    precondition(archived.captures.first?.archived == true)
    try await store.change(w, ["unarchive", "1"])
    let result = try await store.change(w, ["promote", "1", "Follow-up"])
    precondition(result.topic?.id == 2)
    try await store.change(w, ["link", "2", "blocked-by", "1"])
    try await store.change(w, ["retire", "1"])
    let after = try await TrackerStore(executable: store.executable).load(w)[w]!
    precondition(after.captures.isEmpty && after.topics.count == 2)
    let one = after.topics.first { $0.id == 1 }!
    precondition(
      one.retired && one.handover == "Handover" && one.entries.count == 2 && one.deleted.isEmpty
        && one.entries.first?.caption == "Label")
    let two = after.topics.first { $0.id == 2 }!
    precondition(two.related[1] == "blocked-by" && two.entries.first?.caption == "Sample subject")
    try testMixedBatch(store.executable)
    try await testCache(store, helper: helper)
    try await testAreas(store)
    let folder = URL(fileURLWithPath: root).appendingPathComponent("Sam's project")
    try fm.createDirectory(at: folder, withIntermediateDirectories: false)
    let objective = "Sam's check $(echo wrong)\nLine two — $HOME"
    let suite = "tracker-test-" + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set("/legacy", forKey: "folder.tracker")
    let folders = SessionFolders(workspace: w, topic: 2, defaults: defaults)
    precondition(folders.preferred == "/legacy")
    folders.setTopic("/override")
    folders.setWorkspace("/new")
    precondition(folders.preferred == "/override")
    precondition(SessionFolders(workspace: w, topic: nil, defaults: defaults).preferred == "/new")
    precondition(SessionFolders(workspace: "other", topic: 2, defaults: defaults).preferred.isEmpty)
    folders.setTopic(nil)
    precondition(folders.preferred == "/new")
    folders.setWorkspace(nil)
    precondition(folders.preferred.isEmpty)
    for agent in Assistant.allCases {
      let script = try TerminalSession(
        executable: store.executable, directory: folder, workspace: w, topic: 2,
        objective: objective, assistant: agent
      ).command()
      let contents = try String(contentsOf: script, encoding: .utf8)
      precondition(contents.contains("--assistant' '\(agent.binary)'"))
      let p = Process()
      p.executableURL = script
      try p.run()
      p.waitUntilExit()
      precondition(p.terminationStatus == 0 && !fm.fileExists(atPath: script.path))
      let prompt = try String(contentsOf: folder.appendingPathComponent("prompt"), encoding: .utf8)
      precondition(
        prompt.contains("workspace tracker, primary topic 2") && prompt.hasSuffix(objective))
      try fm.removeItem(at: folder.appendingPathComponent("prompt"))
      let snapshot = try await store.load(w)[w]!
      let plan = CmuxPlan(
        data: snapshot, executable: store.executable, assistant: agent, fallback: "",
        defaults: defaults)
      precondition(plan.tabs.allSatisfy { !$0.topic.retired })
      let tab = plan.tabs.first { $0.id == 2 }!
      precondition(!tab.missing && tab.session.resume != nil)
      let fresh = CmuxPlan(
        data: snapshot, executable: store.executable, assistant: agent, fallback: "",
        excludedRecords: Set(plan.tabs.compactMap(\.savedID)),
        defaults: defaults)
      precondition(fresh.tabs.allSatisfy { $0.missing && $0.session.resume == nil })
      let restart = try tab.session.command()
      let layout = try CmuxPlan.layout([restart])
      precondition(layout.contains("terminal") && !layout.contains(objective))
      let resumed = Process()
      resumed.executableURL = restart
      try resumed.run()
      resumed.waitUntilExit()
      precondition(resumed.terminationStatus == 0 && !fm.fileExists(atPath: restart.path))
    }
    print(
      "Desktop integration passed, including folder defaults and simulated Codex and Claude launches and resumes."
    )
  }
}
