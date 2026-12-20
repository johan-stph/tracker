import Foundation

struct TrackerFailure: LocalizedError {
  let errorDescription: String?
  init(_ detail: String) { errorDescription = detail }
}

struct Entry: Identifiable {
  let id: Int
  let kind, value, caption: String
  let scope: String
  let url: URL?
  init(_ item: Record) {
    scope = item.topic.map(String.init) ?? ""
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
  let id: Int
  let topic: Int?
  let kind, value, annotation: String
}
struct Capture: Identifiable {
  let entry: Entry
  let archived: Bool
  var id: Int { entry.id }
}
struct HandoverVersion: Decodable, Identifiable {
  let topic, revision: Int
  let handover, replaced_at: String
  var id: Int { revision }
}
struct Area: Identifiable, Decodable {
  let id: Int
  let name: String
  static let uncategorized = Area(id: 0, name: "Uncategorized")
}

struct TopicGroup: Identifiable {
  struct Row: Identifiable {
    let topic: Topic
    let depth: Int
    let hasChildren: Bool
    var id: Int { topic.id }
  }
  let area: Area
  let count: Int
  let rows: [Row]
  var id: Int { area.id }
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
    let byID = Dictionary(uniqueKeysWithValues: candidates.map { ($0.id, $0) })
    let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
    let matching = candidates.filter { t in
      if search.isEmpty { return true }
      let fields =
        [t.title, t.handover, "#\(t.id)", t.area ?? Area.uncategorized.name]
        + t.entries.flatMap { [$0.kind, $0.value, $0.caption] }
      return fields.contains { $0.localizedCaseInsensitiveContains(search) }
    }
    matches = matching
    var included = Set(matching.map(\.id))
    // Preserve the path to each hit. Opposite-status parents never hide their children.
    for t in matching {
      var cursor = t
      while let id = cursor.parent, let parent = byID[id], included.insert(id).inserted {
        cursor = parent
      }
    }
    let branches = Dictionary(grouping: candidates.filter { included.contains($0.id) }) {
      $0.parent.flatMap { byID[$0] }?.id ?? 0
    }
    let roots = Dictionary(grouping: branches[0] ?? []) { $0.area_id ?? 0 }
    let counts = Dictionary(grouping: matching) { $0.area_id ?? 0 }
    let collapsed = search.isEmpty ? folded : []
    groups = (areas + [.uncategorized]).compactMap { area in
      let count = counts[area.id]?.count ?? 0
      if !search.isEmpty && count == 0 { return nil }
      var rows = [TopicGroup.Row]()
      if !collapsed.contains("a\(area.id)") {
        var stack = (roots[area.id] ?? []).reversed().map { ($0, 0) }
        while let (topic, depth) = stack.popLast() {
          let children = branches[topic.id] ?? []
          rows.append(.init(topic: topic, depth: depth, hasChildren: !children.isEmpty))
          if !collapsed.contains("t\(topic.id)") {
            stack.append(contentsOf: children.reversed().map { ($0, depth + 1) })
          }
        }
      }
      return TopicGroup(area: area, count: count, rows: rows)
    }
  }
}

struct Conversation: Decodable, Identifiable {
  let id, topic: Int
  let assistant, directory, last_used: String
}
struct Topic: Identifiable, Decodable {
  static let empty = Topic(
    id: 0, parent: nil, area_id: nil, area: nil, title: "", handover: "", updated_at: "",
    revision: 0, retired_at: nil)
  let id: Int
  let parent, area_id: Int?
  let area: String?
  let title, handover, updated_at: String
  let revision: Int
  let retired_at: String?
  var retired: Bool { retired_at != nil }
  var age = ""
  var conversations: [Conversation] = []
  var entries: [Entry] = []
  var deleted: [Entry] = []
  var handovers: [HandoverVersion] = []
  var related: [Int: String] = [:]
  enum CodingKeys: CodingKey {
    case id, parent, area_id, area, title, handover, updated_at, revision, retired_at
  }
}
struct Snapshot: Decodable {
  struct Edge: Decodable {
    let source, target: Int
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
    var links: [Int: [Int: String]] = [:]
    for edge in data.edges {
      links[edge.source, default: [:]][edge.target] = edge.kind
      links[edge.target, default: [:]][edge.source] = edge.kind == "related" ? "related" : "blocks"
    }
    for topic in data.topics {
      if let parent = topic.parent {
        links[parent, default: [:]][topic.id] = "child"
        links[topic.id, default: [:]][parent] = "parent"
      }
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
  struct ID: Decodable { let id: Int }
  struct Delivery: Decodable {
    let id: Int
    let topic: Int?
    let archived_at: String?
  }
  let id: Int?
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
    guard let action = arguments.first, ["create", "capture", "file", "promote"].contains(action)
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
  let topic: Int?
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
  let topic: Int
  let objective: String

  var assistant: Assistant = .codex
  var resume: Int? = nil
  var cmuxTab: String? = nil

  static var trackerHome: String {
    ProcessInfo.processInfo.environment["TRACKER_HOME"]
      ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".tracker").path
  }
  static func runningInCmux(_ id: Int) -> Bool {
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
  func command(cmux: URL? = nil) throws -> URL {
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
    var rename = ""
    if let cmux, let cmuxTab {
      // cmux applies the initial shell title asynchronously. Target only our own surface.
      rename = """
        if [[ -n "$CMUX_WORKSPACE_ID" && -n "$CMUX_SURFACE_ID" ]]; then
          /bin/sleep 0.6
          \(quote(cmux.path)) rename-tab --workspace "$CMUX_WORKSPACE_ID" --surface "$CMUX_SURFACE_ID" \(quote(cmuxTab)) >/dev/null || true
        fi
        """
    }
    let script = """
      #!/bin/zsh -f
      /bin/rm -f -- "$0"
      export TRACKER_HOME=\(quote(home))
      export PATH=\(quote(Self.searchPath))
      \(rename)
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
  struct Tab: Identifiable {
    let topic: Topic
    let session: TerminalSession
    let savedID: Int?
    let missing: Bool
    var id: Int { topic.id }
  }
  struct Group: Identifiable {
    let name: String
    let tabs: [Tab]
    var id: String { name }
  }
  let groups: [Group]
  var tabs: [Tab] { groups.flatMap(\.tabs) }

  init(
    data: WorkspaceData, executable: URL, assistant: Assistant, fallback: String,
    automatic: Bool = false, excludedRecords: Set<Int> = [],
    defaults: UserDefaults = .standard
  ) {
    let tree = TopicOutline(
      topics: data.topics, areas: data.areas, retired: false, query: "", folded: [])
    groups = tree.groups.compactMap { group in
      let tabs = group.rows.map { row in
        let t = row.topic
        let latest = t.conversations.first { automatic || $0.assistant == assistant.binary }
        let saved = latest.flatMap { excludedRecords.contains($0.id) ? nil : $0 }
        let agent = Assistant.allCases.first { $0.binary == saved?.assistant } ?? assistant
        let preferred = SessionFolders(workspace: data.name, topic: t.id, defaults: defaults)
          .preferred
        let path = saved?.directory ?? (preferred.isEmpty ? fallback : preferred)
        let session = TerminalSession(
          executable: executable, directory: URL(fileURLWithPath: path.isEmpty ? "/" : path),
          workspace: data.name, topic: t.id, objective: "", assistant: agent, resume: saved?.id,
          cmuxTab: "#\(t.id) " + t.title)
        return Tab(topic: t, session: session, savedID: latest?.id, missing: path.isEmpty)
      }
      return tabs.isEmpty ? nil : Group(name: data.name + " · " + group.area.name, tabs: tabs)
    }
  }

  static func layout(_ files: [URL]) throws -> String {
    let surfaces = files.map { ["type": "terminal", "command": TerminalSession.quote($0.path)] }
    return String(
      decoding: try JSONSerialization.data(withJSONObject: ["pane": ["surfaces": surfaces]]),
      as: UTF8.self)
  }
}
