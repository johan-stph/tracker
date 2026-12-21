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

  static func testCache(_ store: TrackerStore, helper: String, first: String, second: String)
    async throws
  {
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
    try externalWrite(helper, ["add", second, "note", "External edit"])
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
    try await store.change(w, ["context", second, "note", "Internal edit", ""])
    let unchanged = try await store.version()
    precondition(cache.version == unchanged)
    do {
      try await store.change(w, ["handover", first, "0", "Stale"])
      preconditionFailure("Accepted stale handover")
    } catch { precondition(error.localizedDescription.contains("handover changed")) }
  }

  static func testMixedBatch(_ executable: URL) throws {
    let topics = [1, 2, 3].map { id in
      ["id": String(id), "title": "Topic", "revision": 0, "handover": "", "updated_at": ""]
        as [String: Any]
    }
    let records = [
      ["id": "11", "topic": "1", "assistant": "codex", "directory": "/saved", "last_used": ""],
      ["id": "12", "topic": "2", "assistant": "claude", "directory": "/saved", "last_used": ""],
    ]
    let raw = try JSONSerialization.data(
      withJSONObject: [
        "workspace": "example", "topics": topics, "conversations": records, "areas": [],
        "items": [],
        "deleted": [], "inbox": [], "archived": [], "edges": [], "handovers": [],
      ] as [String: Any])
    let data = WorkspaceData(try JSONDecoder().decode(Snapshot.self, from: raw))
    let plan = CmuxPlan(
      data: data, executable: executable, assistant: .codex, fallback: "/fresh",
      automatic: true, excludedRecords: ["11"],
      defaults: UserDefaults(suiteName: UUID().uuidString)!)
    precondition(plan.workspaces.map { $0.session.assistant } == [.codex, .claude, .codex])
    let all = CmuxPlan(
      data: data, executable: executable, assistant: .codex, fallback: "/fresh", automatic: true)
    precondition(all.workspaces.map { $0.session.resume } == ["11", "12", nil])
    let codexOnly = CmuxPlan(
      data: data, executable: executable, assistant: .codex, fallback: "/fresh")
    precondition(codexOnly.workspaces.map(\.savedID) == ["11", nil, nil])
    precondition(plan.workspaces.map(\.savedID) == ["11", "12", nil])
    precondition(plan.workspaces.map { $0.session.resume } == [nil, "12", nil])
    precondition(
      plan.workspaces.map { $0.session.directory.path } == ["/fresh", "/saved", "/fresh"])
  }

  @MainActor
  static func testExport(_ store: TrackerStore, area: String, leaf: String) async throws {
    let second = try await store.change("tracker", ["create", "Sam's colors", area]).id!
    let snapshot = try await store.load("tracker")["tracker"]!
    let plan = CmuxPlan(
      data: snapshot, executable: store.executable, assistant: .codex,
      fallback: TerminalSession.trackerHome)
    let selected: Set<String> = [second, leaf]
    let response = Data(#"{"created":true,"group":{"ref":"workspace_group:42"}}"#.utf8)
    var calls = [[String]]()
    var opened = Set<String>()
    try await plan.launch(
      selected: selected,
      run: { args in
        calls.append(args)
        if args.first == "new-workspace" {
          let path = String(args.last!.dropFirst().dropLast())
          let contents = try String(contentsOfFile: path, encoding: .utf8)
          precondition(contents.contains(args[6] == "Contrast" ? leaf : second))
          try FileManager.default.removeItem(atPath: path)
        }
        return response
      }, opened: { opened.insert($0) })
    precondition(opened == selected && calls.count == 3)
    precondition(
      calls[0] == [
        "--json", "workspace-group", "create", "--name",
        "tracker · UI / Settings / Appearance", "--external-id", "tracker:tracker:" + area,
      ])
    precondition(Set(calls.dropFirst().map { $0[6] }) == ["Sam's colors", "Contrast"])
    for args in calls.dropFirst() {
      precondition(
        args.prefix(6) == [
          "new-workspace", "--group", "workspace_group:42",
          "--group-placement", "end", "--name",
        ])
      precondition(args.contains("--command") && !args.contains("--layout"))
    }
    // A retry must skip the workspace already accepted by cmux.
    enum Failure: Error { case interrupted }
    var scripts = [String]()
    opened.removeAll()
    do {
      try await plan.launch(
        selected: selected,
        run: { args in
          if args.first == "new-workspace" {
            scripts.append(String(args.last!.dropFirst().dropLast()))
            if scripts.count == 2 { throw Failure.interrupted }
          }
          return response
        }, opened: { opened.insert($0) })
      preconditionFailure("Expected launch failure")
    } catch Failure.interrupted {}
    precondition(opened.count == 1 && scripts.count == 2)
    precondition(!FileManager.default.fileExists(atPath: scripts[1]))
    try FileManager.default.removeItem(atPath: scripts[0])
  }

  static func testAreas(_ store: TrackerStore) async throws {
    let w = "tracker"
    let ui = try await store.change(w, ["area", "", "UI", ""]).id!
    let settings = try await store.change(w, ["area", "", "Settings", ui]).id!
    let appearance = try await store.change(w, ["area", "", "Appearance", settings]).id!
    let leaf = try await store.change(w, ["create", "Contrast", appearance]).id!
    let snapshot = try await store.load(w)[w]!
    func outline(_ query: String, _ folded: Set<String>) -> TopicOutline {
      TopicOutline(
        topics: snapshot.topics, areas: snapshot.areas, retired: false, query: query, folded: folded
      )
    }
    precondition(outline("", []).groups[2].rows.map(\.depth) == [2])
    precondition(outline("", ["a" + ui]).groups.count == 2)
    let search = outline("contrast", ["a" + settings])
    precondition(search.groups.count == 3 && search.groups[0].count == 1)
    precondition(search.navigable.map(\.id) == [leaf])
    try await testExport(store, area: appearance, leaf: leaf)
    try await store.change(w, ["move", leaf, ""])
    for area in [appearance, settings, ui] { try await store.change(w, ["removeArea", area]) }
    let final = try await store.load(w)[w]!
    precondition(final.areas.isEmpty && final.topics.first { $0.id == leaf }?.area_id == nil)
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
    let firstID = first.id!
    try await store.change(w, ["context", "", "repo", "https://example.org/repo", ""])
    try await store.change(w, ["context", firstID, "note", "A local note", ""])
    try await store.change(w, ["rename", firstID, "Updated title"])
    try await store.change(w, ["handover", firstID, "0", "Handover"])
    try externalWrite(helper, ["add", firstID, "note", "Saved directly"])
    let before = try await store.load(w)[w]!
    precondition(before.topics.first?.entries.first?.value == "Saved directly")
    precondition(before.topics.first?.title == "Updated title" && before.shared.count == 1)
    try await store.change(
      w, ["editItem", firstID, before.topics.first!.entries.first!.id, "Corrected", "Label"])
    try await store.change(w, ["retireItem", firstID, before.topics.first!.entries.first!.id])
    try await store.change(w, ["retireItem", "", before.shared.first!.id])
    try await store.change(w, ["handover", firstID, "1", ""])
    let deleted = try await store.load(w)[w]!
    precondition(deleted.deletedShared.first?.scope == "" && deleted.shared.isEmpty)
    precondition(deleted.topics.first?.deleted.first?.value == "Corrected")
    precondition(deleted.topics.first?.handovers.first?.handover == "Handover")
    try await store.change(w, ["restoreItem", firstID, before.topics.first!.entries.first!.id])
    try await store.change(w, ["restoreItem", "", before.shared.first!.id])
    try await store.change(w, ["handover", firstID, "2", "Handover"])
    let item = try await store.change(
      w, ["capture", "ref", "https://outlook.example/message", "Sample subject"])
    let entry = item.entry!.id
    try await store.change(w, ["archive", entry])
    let archived = try await store.load(w)[w]!
    precondition(archived.captures.first?.archived == true)
    try await store.change(w, ["unarchive", entry])
    let result = try await store.change(w, ["promote", entry, "Follow-up"])
    let secondID = result.topic!.id
    try await store.change(w, ["link", secondID, "blocked-by", firstID])
    try await store.change(w, ["retire", firstID])
    let after = try await TrackerStore(executable: store.executable).load(w)[w]!
    precondition(after.captures.isEmpty && after.topics.count == 2)
    let one = after.topics.first { $0.id == firstID }!
    precondition(
      one.retired && one.handover == "Handover" && one.entries.count == 2 && one.deleted.isEmpty
        && one.entries.first?.caption == "Label")
    let two = after.topics.first { $0.id == secondID }!
    precondition(
      two.related[firstID] == "blocked-by" && two.entries.first?.caption == "Sample subject")
    try testMixedBatch(store.executable)
    try await testCache(store, helper: helper, first: firstID, second: secondID)
    try await testAreas(store)
    let folder = URL(fileURLWithPath: root).appendingPathComponent("Sam's project")
    try fm.createDirectory(at: folder, withIntermediateDirectories: false)
    let objective = "Sam's check $(echo wrong)\nLine two — $HOME"
    let suite = "tracker-test-" + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set("/legacy", forKey: "folder.tracker")
    let folders = SessionFolders(workspace: w, topic: secondID, defaults: defaults)
    precondition(folders.preferred == "/legacy")
    folders.setTopic("/override")
    folders.setWorkspace("/new")
    precondition(folders.preferred == "/override")
    precondition(SessionFolders(workspace: w, topic: nil, defaults: defaults).preferred == "/new")
    precondition(
      SessionFolders(workspace: "other", topic: secondID, defaults: defaults).preferred.isEmpty)
    folders.setTopic(nil)
    precondition(folders.preferred == "/new")
    folders.setWorkspace(nil)
    precondition(folders.preferred.isEmpty)
    for agent in Assistant.allCases {
      let script = try TerminalSession(
        executable: store.executable, directory: folder, workspace: w, topic: secondID,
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
        prompt.contains("workspace tracker, primary topic \(secondID)")
          && prompt.hasSuffix(objective))
      try fm.removeItem(at: folder.appendingPathComponent("prompt"))
      let snapshot = try await store.load(w)[w]!
      let plan = CmuxPlan(
        data: snapshot, executable: store.executable, assistant: agent, fallback: "",
        defaults: defaults)
      precondition(plan.workspaces.allSatisfy { !$0.topic.retired })
      let job = plan.workspaces.first { $0.id == secondID }!
      precondition(!job.missing && job.session.resume != nil)
      let fresh = CmuxPlan(
        data: snapshot, executable: store.executable, assistant: agent, fallback: "",
        excludedRecords: Set(plan.workspaces.compactMap(\.savedID)),
        defaults: defaults)
      precondition(fresh.workspaces.allSatisfy { $0.missing && $0.session.resume == nil })
      let restart = try job.session.command()
      let resumed = Process()
      resumed.executableURL = restart
      try resumed.run()
      resumed.waitUntilExit()
      precondition(resumed.terminationStatus == 0 && !fm.fileExists(atPath: restart.path))
    }
    try await testIntake(store)
    print(
      "Desktop integration passed, including folder defaults and simulated Codex and Claude launches and resumes."
    )
  }

  static func testIntake(_ store: TrackerStore) async throws {
    let w = "tracker"
    let original = "Sample Outlook paste\n  body  "
    let receipt = try await store.change("", ["receive", original, "", try encoded([w])])
    let message = try await store.intake().messages.first!
    precondition(message.id == receipt.id && message.original == original)
    let initial = try await store.intake()
    let blank = await Review.draft(message, initial)
    precondition(blank.workspace.isEmpty && blank.newWorkspace == nil)
    let routes = try await store.routing(message.allowed)
    let result = try Analyzer.run(message, routing: routes)
    try await store.change("", ["suggest", message.id, try encoded(result), ""])
    let pending = try await store.intake().messages.first!
    precondition(pending.proposal?.title == "Proposal" && pending.topic == nil)
    try await store.change("", ["dismiss", message.id, "archive"])
    do {
      try await store.change(w, ["accept", message.id, "", "Wrong", "", "No"])
      preconditionFailure("Accepted an archived capture")
    } catch {}
    try await store.change("", ["dismiss", message.id, "restore"])
    let filed = try await store.change(
      w, ["accept", message.id, "", result.title, "", result.summary])
    let snapshot = try await store.load(w)[w]!
    precondition(!snapshot.topics.contains { $0.title == "Wrong" })
    let target = snapshot.topics.first { $0.id == filed.topic?.id }!
    precondition(target.entries.map(\.value) == [result.summary])
    var person = Person(name: "Alex", emails: "alex@example.com", greeting: "Dear Alex")
    person.links = [Relationship(person: person.id, workspace: w, topic: target.id, role: "Lead")]
    try await store.change("", ["person", try encoded(person)])
    let data = try await store.intake()
    precondition(
      data.messages.first?.original == original && data.messages.first?.topic == target.id)
    precondition(data.person(person.id).links == person.links)
    let scoped = try await store.routing([w, "other"])
    precondition(scoped[0].contains(person.emails) && !scoped[1].contains(person.emails))
    try await store.change("", ["receive", "Unrelated orchestra rehearsal", "", try encoded([w])])
    let unrelated = try await store.intake().messages.first!
    let suggestion = try Analyzer.run(unrelated, routing: routes)
    try await store.change("", ["suggest", unrelated.id, try encoded(suggestion), ""])
    let before = try await store.load(w)
    precondition(!before.names.contains("orchestra"))
    let inbox = try await store.intake()
    let draft = await Review.draft(inbox.messages.first!, inbox)
    precondition(draft.workspace.isEmpty && draft.newWorkspace == "orchestra")
    do {
      try await store.change(
        w, ["acceptNewWorkspace", w, unrelated.id, draft.title, draft.summary])
      preconditionFailure("Reused an existing workspace")
    } catch {}
    let created = try await store.change(
      w, ["acceptNewWorkspace", "orchestra", unrelated.id, draft.title, draft.summary])
    let after = try await store.load("orchestra", cache: before)
    precondition(after["orchestra"]?.topics.first?.id == created.topic?.id && created.topic != nil)
    let archive = try await store.intake()
    precondition(archive.messages.first?.workspace == "orchestra")
  }
}
