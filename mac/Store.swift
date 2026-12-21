import Foundation

struct TrackerFailure: LocalizedError {
  let errorDescription: String?
  init(_ detail: String) { errorDescription = detail }
}

struct Entry: Identifiable {
  let id: String
  let kind, value, caption: String
  let scope: String
  let url: URL?
  init(_ item: Record) {
    scope = item.topic ?? ""
    id = item.id
    value = item.value
    caption = item.annotation
    let parsed = URL(string: value)
    let host = parsed?.host?.lowercased() ?? ""
    url =
      ["ref", "repo"].contains(item.kind)
        && ["http", "https"].contains(parsed?.scheme?.lowercased()) && !host.isEmpty ? parsed : nil
    if item.kind == "ref" && host.hasPrefix("outlook.") {
      kind = "Outlook"
    } else if item.kind == "ref" && host.hasSuffix(".slack.com") {
      kind = "Slack"
    } else if item.kind == "ref" && host.hasPrefix("teams.") {
      kind = "Teams"
    } else if item.kind == "ref" && parsed?.pathExtension.lowercased() == "xlsx" {
      kind = "Excel"
    } else {
      kind =
        ["ref": "Reference", "repo": "Repository"][item.kind]
        ?? item.kind.capitalized
    }
  }
}

struct Record: Decodable {
  let id: String
  let topic: String?
  let kind, value, annotation: String
}
struct Capture: Identifiable {
  let entry: Entry
  let archived: Bool
  var message: Message? = nil
  var id: String { entry.id }
}
struct HandoverVersion: Decodable, Identifiable {
  let topic: String
  let revision: Int
  let handover, replaced_at: String
  var id: Int { revision }
}
struct Area: Identifiable, Decodable {
  let id: String
  let name, path: String
  let parent: String?
  let depth: Int
  static let uncategorized = Area(
    id: "", name: "Uncategorized", path: "Uncategorized", parent: nil, depth: 0)
}

extension Array where Element == Area {
  func lineage(_ id: String?) -> [String] {
    var path = [id ?? ""]
    while let parent = first(where: { $0.id == path.last })?.parent { path.append(parent) }
    return path
  }
}

struct TopicGroup: Identifiable {
  struct Row: Identifiable {
    let topic: Topic
    let depth: Int
    var id: String { topic.id }
  }
  let area: Area
  let count: Int
  let rows: [Row]
  var id: String { area.id }
}

struct TopicOutline {
  let groups: [TopicGroup]
  let matches: [Topic]
  var navigable: [Topic] {
    let ids = Set(matches.map(\.id))
    return groups.flatMap { $0.rows.map(\.topic) }.filter { ids.contains($0.id) }
  }

  init(topics: [Topic], areas: [Area], retired: Bool, query: String, folded: Set<String>) {
    let candidates = topics.filter { $0.retired == retired }
    let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
    let matching = candidates.filter { t in
      if search.isEmpty { return true }
      let fields =
        [t.title, t.handover, t.area ?? Area.uncategorized.name]
        + t.entries.flatMap { [$0.kind, $0.value, $0.caption] }
      return fields.contains { $0.localizedCaseInsensitiveContains(search) }
    }
    matches = matching
    let direct = Dictionary(grouping: matching) { $0.area_id ?? "" }
    let children = Dictionary(grouping: areas, by: \.parent)
    let collapsed = search.isEmpty ? folded : []
    var counts = direct.mapValues(\.count)
    for area in areas.sorted(by: { $0.depth > $1.depth }) {
      if let parent = area.parent {
        let count = counts[area.id] ?? 0
        counts[parent, default: 0] += count
      }
    }
    var result = [TopicGroup]()
    var stack = ((children[nil] ?? []) + [.uncategorized]).reversed().map { $0 }
    while let area = stack.popLast() {
      let count = counts[area.id] ?? 0
      if !search.isEmpty && count == 0 { continue }
      let closed = collapsed.contains("a" + area.id)
      let rows = (closed ? [] : direct[area.id] ?? []).map {
        TopicGroup.Row(topic: $0, depth: area.depth)
      }
      result.append(TopicGroup(area: area, count: count, rows: rows))
      if !closed { stack.append(contentsOf: (children[area.id] ?? []).reversed()) }
    }
    groups = result
  }
}

struct Conversation: Decodable, Identifiable {
  let id, topic: String
  let assistant, directory, last_used: String
}
struct Topic: Identifiable, Decodable {
  static let empty = Topic(
    id: "", area_id: nil, area: nil, title: "", handover: "", updated_at: "",
    revision: 0, retired_at: nil)
  let id: String
  let area_id: String?
  let area: String?
  let title, handover, updated_at: String
  let revision: Int
  let retired_at: String?
  var retired: Bool { retired_at != nil }
  var legacy_folder: String?
  var age = ""
  var conversations: [Conversation] = []
  var entries: [Entry] = []
  var deleted: [Entry] = []
  var handovers: [HandoverVersion] = []
  var related: [String: String] = [:]
  enum CodingKeys: CodingKey {
    case id, legacy_folder, area_id, area, title, handover, updated_at, revision, retired_at
  }
}
struct Snapshot: Decodable {
  struct Edge: Decodable {
    let source, target: String
    let kind: String
  }
  let workspace: String
  let areas: [Area]
  let topics: [Topic]
  let items, deleted, inbox, archived: [Record]
  let conversations: [Conversation]
  let handovers: [HandoverVersion]
  let edges: [Edge]
}

struct WorkspaceData {
  let name: String
  let areas: [Area]
  let topics: [Topic]
  let shared, deletedShared: [Entry]
  let captures: [Capture]

  init(_ data: Snapshot) {
    name = data.workspace
    areas = data.areas
    captures =
      data.inbox.map { Capture(entry: Entry($0), archived: false) }
      + data.archived.map { Capture(entry: Entry($0), archived: true) }
    let items = Dictionary(grouping: data.items, by: \.topic)
    let deleted = Dictionary(grouping: data.deleted, by: \.topic)
    deletedShared = (deleted[nil] ?? []).map(Entry.init)
    let conversations = Dictionary(grouping: data.conversations, by: \.topic)
    let handovers = Dictionary(grouping: data.handovers, by: \.topic)
    shared = (items[nil] ?? []).map(Entry.init)
    var links: [String: [String: String]] = [:]
    for edge in data.edges {
      links[edge.source, default: [:]][edge.target] = edge.kind
      links[edge.target, default: [:]][edge.source] = edge.kind == "related" ? "related" : "blocks"
    }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
    let relative = RelativeDateTimeFormatter()
    relative.unitsStyle = .abbreviated
    topics = data.topics.map { input in
      var t = input
      t.conversations = conversations[t.id] ?? []
      t.entries = (items[t.id] ?? []).map(Entry.init)
      t.deleted = (deleted[t.id] ?? []).map(Entry.init)
      t.handovers = handovers[t.id] ?? []
      t.related = links[t.id] ?? [:]
      t.age =
        formatter.date(from: t.updated_at).map {
          relative.localizedString(for: $0, relativeTo: Date())
        } ?? t.updated_at
      return t
    }
  }
}

struct Receipt: Decodable {
  struct ID: Decodable { let id: String }
  struct Delivery: Decodable {
    let id: String
    let topic: String?
    let archived_at: String?
  }
  let id: String?
  let topic: ID?
  let entry: Delivery?
}

// Only TrackerStore owns a connection. Its synchronous actor methods serialize
// access, including the complete transaction for each change.
private final class EngineConnection {
  let handle: OpaquePointer
  init() throws {
    var error: UnsafeMutablePointer<CChar>?
    guard let handle = tracker_open(&error) else { throw Self.failure(error) }
    self.handle = handle
  }
  deinit { tracker_close(handle) }

  private static func failure(_ text: UnsafeMutablePointer<CChar>?) -> TrackerFailure {
    guard let text else { return TrackerFailure("Tracker engine unavailable.") }
    defer { tracker_free(text) }
    return TrackerFailure(String(cString: text))
  }

  func version() throws -> Int64 {
    var error: UnsafeMutablePointer<CChar>?
    let v = tracker_version(handle, &error)
    guard error == nil else { throw Self.failure(error) }
    return v
  }

  func run(_ workspace: String, _ arguments: [String]) throws -> Data {
    guard !workspace.utf8.contains(0), !arguments.contains(where: { $0.utf8.contains(0) }) else {
      throw TrackerFailure("Invalid null character.")
    }
    let request = String(decoding: try JSONEncoder().encode(arguments), as: UTF8.self)
    var error: UnsafeMutablePointer<CChar>?
    guard let result = tracker_call(handle, workspace, request, &error) else {
      throw Self.failure(error)
    }
    defer { tracker_free(result) }
    return Data(bytes: result, count: strlen(result))
  }
}

struct WorkspaceCache {
  fileprivate(set) var version: Int64 = -1
  fileprivate(set) var names: [String] = []
  fileprivate var snapshots: [String: WorkspaceData] = [:]
  subscript(name: String) -> WorkspaceData? { snapshots[name] }
}

actor TrackerStore {
  static let live = TrackerStore(
    executable: Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/tracker"))
  nonisolated let executable: URL
  init(executable: URL) { self.executable = executable }
  private var engine: EngineConnection?
  private func connection() throws -> EngineConnection {
    if let engine { return engine }
    let opened = try EngineConnection()
    engine = opened
    return opened
  }

  func version() throws -> Int64 { try connection().version() }

  // Read data_version before loading so a concurrent external commit cannot
  // be mistaken for one already reflected in this snapshot.
  func load(_ preferred: String, cache: WorkspaceCache = WorkspaceCache()) throws -> WorkspaceCache
  {
    struct Space: Decodable { let name: String }
    let engine = try connection()
    let decoder = JSONDecoder()
    let v = try engine.version()
    var next = cache
    if next.version != v || !next.names.contains(preferred) {
      next.names = try decoder.decode([Space].self, from: engine.run(preferred, ["spaces"])).map(
        \.name)
      next.snapshots.removeAll()
      next.version = v
    }
    let name = next.names.contains(preferred) ? preferred : "other"
    let snapshot = try decoder.decode(Snapshot.self, from: engine.run(name, ["snapshot"]))
    next.snapshots[name] = WorkspaceData(snapshot)
    return next
  }

  @discardableResult
  func change(_ workspace: String, _ arguments: [String]) throws -> Receipt {
    let data = try connection().run(workspace, arguments)
    guard let action = arguments.first,
      ["receive", "acceptNewWorkspace", "accept", "area", "create", "capture", "file", "promote"]
        .contains(action)
    else {
      return Receipt(id: nil, topic: nil, entry: nil)
    }
    return try JSONDecoder().decode(Receipt.self, from: data)
  }

  // With the persistent connection open SQLite retains the WAL. Observe
  // writes, then use data_version to distinguish other writers from ourselves.
  nonisolated static func databaseEvents() -> AsyncStream<Void> {
    let root =
      ProcessInfo.processInfo.environment["TRACKER_HOME"]
      ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".tracker").path
    return AsyncStream(bufferingPolicy: .bufferingNewest(1)) { stream in
      let fd = open(root + "/tracker.db-wal", O_EVTONLY)
      guard fd >= 0 else {
        stream.finish()
        return
      }
      let source = DispatchSource.makeFileSystemObjectSource(
        fileDescriptor: fd, eventMask: [.write, .extend], queue: .global(qos: .utility))
      source.setEventHandler { stream.yield(()) }
      source.setCancelHandler { close(fd) }
      stream.onTermination = { _ in source.cancel() }
      source.resume()
      stream.yield(())
    }
  }
}

enum Assistant: String, CaseIterable {
  case codex = "Codex"
  case claude = "Claude Code"
  var binary: String { self == .codex ? "codex" : "claude" }
}

enum SessionTerminal: String, CaseIterable {
  case terminal = "Terminal"
  case ghostty = "Ghostty"
  case cmux
}

struct SessionFolders {
  let workspace: String
  let topic: String?
  var defaults: UserDefaults = .standard
  private var workspaceKey: String { "folder." + workspace }
  private var topicKey: String? { topic.map { "topicFolder.\(workspace).\($0)" } }
  var workspacePath: String? { defaults.string(forKey: workspaceKey) }
  var topicPath: String? { topicKey.flatMap { defaults.string(forKey: $0) } }
  var preferred: String { topicPath ?? workspacePath ?? "" }

  func setWorkspace(_ path: String?) { defaults.set(path, forKey: workspaceKey) }
  func setTopic(_ path: String?) {
    if let topicKey { defaults.set(path, forKey: topicKey) }
  }
}

struct TerminalSession {
  let executable: URL
  let directory: URL
  let workspace: String
  let topic: String
  let objective: String

  var assistant: Assistant = .codex
  var resume: String? = nil

  static var trackerHome: String {
    ProcessInfo.processInfo.environment["TRACKER_HOME"]
      ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".tracker").path
  }
  static func runningInCmux(_ id: String) -> Bool {
    let path = URL(fileURLWithPath: trackerHome).appendingPathComponent("cmux-\(id).lock")
    guard let handle = try? FileHandle(forReadingFrom: path) else { return false }
    defer { try? handle.close() }
    return flock(handle.fileDescriptor, LOCK_SH | LOCK_NB) != 0 && errno == EWOULDBLOCK
  }

  static var searchPath: String {
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    return (ProcessInfo.processInfo.environment["PATH"] ?? "")
      + ":\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
  }

  static func locate(_ binary: String) -> URL? {
    for dir in searchPath.split(separator: ":") where dir.hasPrefix("/") {
      let url = URL(fileURLWithPath: String(dir)).appendingPathComponent(binary)
      if FileManager.default.isExecutableFile(atPath: url.path) { return url }
    }
    return nil
  }

  static func quote(_ s: String) -> String {
    "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
  }

  // Terminal opens an owner-only, single-use script. Never evaluate message content.
  func command() throws -> URL {
    let fm = FileManager.default
    var isFolder: ObjCBool = false
    guard fm.fileExists(atPath: directory.path, isDirectory: &isFolder), isFolder.boolValue else {
      throw TrackerFailure("Choose an existing working directory.")
    }
    let home = Self.trackerHome
    let resumeArgs = resume.map { ["--resume", String($0)] } ?? []
    let args =
      [
        executable.path, "-w", workspace, "--json", "start", "--assistant", assistant.binary,
        String(topic),
      ]
      + resumeArgs + (objective.isEmpty ? [] : [objective])
    guard !objective.utf8.contains(0), objective != "--dry-run" else {
      throw TrackerFailure("Choose a different session objective.")
    }
    let quote = Self.quote
    let script = """
      #!/bin/zsh -f
      /bin/rm -f -- "$0"
      export TRACKER_HOME=\(quote(home))
      export PATH=\(quote(Self.searchPath))
      cd -- \(quote(directory.path)) || exit 1
      exec \(args.map(quote).joined(separator: " "))
      """
    let file = fm.temporaryDirectory.appendingPathComponent("Tracker-\(UUID().uuidString).command")
    guard
      fm.createFile(
        atPath: file.path, contents: Data(script.utf8), attributes: [.posixPermissions: 0o700])
    else {
      throw TrackerFailure("Could not prepare the Terminal session.")
    }
    return file
  }
}

struct CmuxPlan {
  struct Workspace: Identifiable {
    let topic: Topic
    let session: TerminalSession
    let savedID: String?
    let missing: Bool
    var id: String { topic.id }
  }
  struct Group: Identifiable {
    let name: String
    let workspaces: [Workspace]
    let id: String
  }
  let groups: [Group]
  var workspaces: [Workspace] { groups.flatMap(\.workspaces) }

  init(
    data: WorkspaceData, executable: URL, assistant: Assistant, fallback: String,
    automatic: Bool = false, excludedRecords: Set<String> = [],
    defaults: UserDefaults = .standard
  ) {
    let tree = TopicOutline(
      topics: data.topics, areas: data.areas, retired: false, query: "", folded: [])
    groups = tree.groups.compactMap { group in
      let workspaces = group.rows.map { row in
        let t = row.topic
        let latest = t.conversations.first { automatic || $0.assistant == assistant.binary }
        let saved = latest.flatMap { excludedRecords.contains($0.id) ? nil : $0 }
        let agent = Assistant.allCases.first { $0.binary == saved?.assistant } ?? assistant
        let preferred = SessionFolders(
          workspace: data.name, topic: t.legacy_folder ?? t.id, defaults: defaults
        )
        .preferred
        let path = saved?.directory ?? (preferred.isEmpty ? fallback : preferred)
        let session = TerminalSession(
          executable: executable, directory: URL(fileURLWithPath: path.isEmpty ? "/" : path),
          workspace: data.name, topic: t.id, objective: "", assistant: agent, resume: saved?.id)
        return Workspace(topic: t, session: session, savedID: latest?.id, missing: path.isEmpty)
      }
      return workspaces.isEmpty
        ? nil
        : Group(
          name: data.name + " · " + group.area.path, workspaces: workspaces,
          id: "tracker:" + data.name + ":"
            + (group.area.id.isEmpty ? "uncategorized" : group.area.id))
    }
  }

  // Prepare all scripts before creating any groups. Once cmux accepts a
  // workspace, its terminal owns the script even if a later launch fails.
  @MainActor
  func launch(
    selected: Set<String>,
    run: ([String]) async throws -> Data,
    opened: (String) -> Void
  ) async throws {
    var pending = [String: URL]()
    defer {
      for url in pending.values { try? FileManager.default.removeItem(at: url) }
    }
    for job in workspaces where selected.contains(job.id) && !TerminalSession.runningInCmux(job.id)
    {
      let agent = job.session.assistant
      guard TerminalSession.locate(agent.binary) != nil else {
        throw TrackerFailure("Install " + agent.rawValue + " first.")
      }
      guard !job.missing else { throw TrackerFailure("Choose a working folder.") }
      pending[job.id] = try job.session.command()
    }
    guard !pending.isEmpty else {
      throw TrackerFailure("The selected topics are already running.")
    }
    for group in groups {
      let jobs = group.workspaces.filter { pending[$0.id] != nil }
      guard !jobs.isEmpty else { continue }
      let response = try await run([
        "--json", "workspace-group", "create", "--name", group.name, "--external-id", group.id,
      ])
      let ref = try Self.groupRef(response)
      for job in jobs {
        guard let file = pending[job.id] else { continue }
        _ = try await run([
          "new-workspace", "--group", ref, "--group-placement", "end",
          "--name", job.topic.title, "--focus", "false",
          "--cwd", job.session.directory.path, "--command", TerminalSession.quote(file.path),
        ])
        pending.removeValue(forKey: job.id)
        opened(job.id)
      }
    }
  }

  static func groupRef(_ data: Data) throws -> String {
    struct Response: Decodable {
      struct Group: Decodable { let ref: String }
      let group: Group
    }
    if let ref = try? JSONDecoder().decode(Response.self, from: data).group.ref,
      ref.hasPrefix("workspace_group:")
    {
      return ref
    }
    throw TrackerFailure("cmux did not return a workspace group reference.")
  }
}

extension SessionTerminal {
  @discardableResult
  static func openCmux(_ app: URL, _ args: [String]) async throws -> Data {
    let process = Process()
    process.executableURL = app
    process.arguments = args
    let output = Pipe()
    process.standardOutput = output
    try process.run()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
      throw TrackerFailure(
        "Could not open the session. Check that cmux is running, supports workspace groups and allows external CLI access."
      )
    }
    return data
  }
}

extension TrackerStore {
  func intake() throws -> IntakeData {
    try JSONDecoder().decode(IntakeData.self, from: connection().run("", ["intake"]))
  }

  func routing(_ scopes: [String]) throws -> [String] {
    try scopes.map { String(decoding: try connection().run($0, ["routing"]), as: UTF8.self) }
  }
}
