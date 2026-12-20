import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct TopicDrag: Codable, Transferable {
  let workspace: String
  let id: Int
  static var transferRepresentation: some TransferRepresentation {
    CodableRepresentation(
      contentType: UTType(exportedAs: "local.tracker.desktop.topic", conformingTo: .data)
    )
    .visibility(.ownProcess)
  }
}

let accent = Color(red: 0.32, green: 0.29, blue: 0.81)
let ink = Color(red: 0.115, green: 0.12, blue: 0.165)
let muted = Color(red: 0.39, green: 0.40, blue: 0.46)
let line = ink.opacity(0.09)
let amber = Color(red: 0.68, green: 0.36, blue: 0.06)
let graphite = Color(red: 0.118, green: 0.121, blue: 0.17)
let lilac = Color(red: 0.77, green: 0.76, blue: 1)
let jade = Color(red: 0.05, green: 0.48, blue: 0.36)

struct SelectionSurface: ViewModifier {
  let selected: Bool
  @State private var hovered = false
  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
    content
      .background(selected ? Color.white : hovered ? ink.opacity(0.04) : .clear, in: shape)
      .overlay(shape.strokeBorder(selected ? line : .clear))
      .shadow(color: ink.opacity(selected ? 0.055 : 0), radius: 3, y: 2)
      .contentShape(Rectangle())
      .onHover { hovered = $0 }
      .animation(.easeOut(duration: 0.14), value: hovered)
  }
}

struct SessionStyle: ButtonStyle {
  @State private var hovered = false
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .foregroundStyle(.white).padding(.horizontal, 14).frame(height: 37)
      .background(hovered ? accent.opacity(0.92) : accent, in: .rect(cornerRadius: 10))
      .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.black.opacity(0.08)))
      .shadow(color: accent.opacity(hovered ? 0.24 : 0.13), radius: hovered ? 7 : 3, y: 2)
      .scaleEffect(configuration.isPressed ? 0.97 : 1)
      .onHover { hovered = $0 }
      .animation(.easeOut(duration: 0.13), value: hovered)
      .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
  }
}

extension SessionTerminal {
  @MainActor func resolve() throws -> URL {
    if self == .cmux {
      if let cli = TerminalSession.locate("cmux") { return cli }
      let bundled = URL(fileURLWithPath: "/Applications/cmux.app/Contents/Resources/bin/cmux")
      if FileManager.default.isExecutableFile(atPath: bundled.path) { return bundled }
    } else if let url = NSWorkspace.shared.urlForApplication(
      withBundleIdentifier: self == .terminal ? "com.apple.Terminal" : "com.mitchellh.ghostty"
    ) {
      return url
    }
    throw TrackerFailure("Install \(rawValue) or choose another terminal in Settings.")
  }

  @MainActor func open(_ script: URL, using app: URL) async throws {
    switch self {
    case .terminal:
      _ = try await NSWorkspace.shared.open(
        [script], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    case .ghostty:
      let config = NSWorkspace.OpenConfiguration()
      config.createsNewApplicationInstance = true
      config.arguments = ["-e", script.path]
      _ = try await NSWorkspace.shared.openApplication(at: app, configuration: config)
    case .cmux:
      try await Self.openCmux(
        app, ["new-workspace", "--command", TerminalSession.quote(script.path)])
    }
  }

  @MainActor static func openCmux(_ app: URL, _ args: [String]) async throws {
    let process = Process()
    process.executableURL = app
    process.arguments = args
    let status = try await withCheckedThrowingContinuation {
      (reply: CheckedContinuation<Int32, Error>) in
      process.terminationHandler = { reply.resume(returning: $0.terminationStatus) }
      do { try process.run() } catch { reply.resume(throwing: error) }
    }
    guard status == 0 else {
      throw TrackerFailure(
        "Could not create a cmux workspace. Check that cmux is running and allows external CLI access."
      )
    }
  }
}

struct ShortcutRows: View {
  var body: some View {
    let rows = [
      ("Inbox / Quick capture", "⌘I  /  ⇧⌘I"), ("New workspace", "⇧⌘N"), ("New topic", "⌘N"),
      ("Search topics", "⌘F"),
      ("Switch workspace", "⌘1 – ⌘9"), ("Previous / next topic", "⌥↑  /  ⌥↓"),
      ("Active / Retired", "⌥1 – ⌥2"), ("Context / History / Connections", "⌥⌘1 – ⌥⌘3"),
      ("Edit handover", "⇧⌘E"), ("Add context", "⇧⌘A"), ("Start session", "⌘↩"), ("Refresh", "⌘R"),
      ("Settings", "⌘,"), ("Toggle sidebar", "⌃⌘S"), ("Keyboard shortcuts", "⌘/"),
    ]
    ForEach(rows.indices, id: \.self) { i in
      HStack {
        Text(rows[i].0)
        Spacer()
        Text(rows[i].1).font(.system(size: 13, weight: .medium))
          .padding(.horizontal, 8).padding(.vertical, 3).background(
            accent.opacity(0.07), in: .rect(cornerRadius: 5))
      }
    }
  }
}

struct LaunchOptions: View {
  @Binding var assistant: Assistant
  @Binding var terminal: SessionTerminal

  var body: some View {
    Picker(selection: $assistant) {
      ForEach(Assistant.allCases, id: \.self) { Text($0.rawValue) }
    } label: {
      Label("Assistant", systemImage: "sparkles")
    }
    Picker(selection: $terminal) {
      ForEach(SessionTerminal.allCases, id: \.self) { Text($0.rawValue) }
    } label: {
      Label("Terminal", systemImage: "terminal")
    }
  }
}

struct SessionSettings: View {
  @AppStorage("assistant") var assistant = Assistant.codex
  @AppStorage("terminal") var terminal = SessionTerminal.terminal

  var body: some View {
    TabView {
      Tab("Sessions", systemImage: "terminal") {
        Form {
          Section {
            LaunchOptions(assistant: $assistant, terminal: $terminal)
          } header: {
            Text("Session defaults")
          } footer: {
            Text("You can change either choice when starting a session.")
          }
          Section("Working folders") {
            Label {
              Text(
                "In Start session, choose a folder and open Folder defaults to save it for a workspace or topic. Topic folders take priority."
              )
              .fixedSize(horizontal: false, vertical: true)
            } icon: {
              Image(systemName: "folder")
            }
          }
        }.formStyle(.grouped)
      }
      Tab("Shortcuts", systemImage: "keyboard") {
        ScrollView {
          VStack(spacing: 12) { ShortcutRows() }.padding(22)
        }
      }
    }.frame(width: 480, height: 320).tint(accent)
  }
}

struct Panel: View {
  @AppStorage("assistant") var defaultAssistant = Assistant.codex
  @AppStorage("terminal") var defaultTerminal = SessionTerminal.terminal
  @State var assistant = Assistant.codex
  @State var terminal = SessionTerminal.terminal
  @State var folderNote = ""
  var folders: SessionFolders {
    SessionFolders(workspace: workspace, topic: filter == 2 ? nil : selected)
  }
  func resetDirectory() {
    directory = folders.preferred
    folderNote =
      folders.topicPath != nil ? "Topic default" : directory.isEmpty ? "" : "Workspace default"
  }
  @State var data: WorkspaceData?
  @State var busy = false
  @State var problem = ""
  @State var directory = ""
  @State var retiring: Entry?
  @State var relation = "related"
  @State var expanded: Int?
  @AppStorage("lastWorkspace") var lastWorkspace = "tracker"
  @AppStorage("collapsed") var collapsed = false
  var workspace: String { data?.name ?? lastWorkspace }
  var topics: [Topic] { data?.topics ?? [] }
  var scoped: [Topic] { topics }
  var spaces: [String] { cache.names }
  var captures: [Capture] { data?.captures ?? [] }
  var shared: [Entry] { data?.shared ?? [] }
  let store = TrackerStore.live

  @State var cache = WorkspaceCache()
  @State var loading = false
  @State var generation = 0
  @State var dirty = false
  @State var checking = false

  func activate(_ name: String, _ result: WorkspaceData?) {
    let changed = data?.name != name
    data = result
    if lastWorkspace != name { lastWorkspace = name }
    if changed {
      folded = Set(UserDefaults.standard.stringArray(forKey: "topicOutline.\(name)") ?? [])
      query = ""
      filter = 0
      archived = false
      picked = nil
      expanded = nil
      searching = false
      select(result?.topics.first(where: { !$0.retired })?.id ?? 0)
    }
  }

  func install(_ next: WorkspaceCache, preferred: String) {
    cache = next
    let name = next.names.contains(preferred) ? preferred : "other"
    activate(name, next[name])
  }

  func reload(_ name: String? = nil) {
    guard !busy, sheet.isEmpty else { return }
    generation += 1
    let request = generation
    let target = name ?? workspace
    loading = true
    Task {
      defer { if generation == request { loading = false } }
      do {
        let next = try await store.load(target, cache: cache)
        guard generation == request, sheet.isEmpty, !busy else {
          dirty = true
          return
        }
        install(next, preferred: target)
      } catch {
        if generation == request { problem = error.localizedDescription }
      }
    }
  }

  // Coalesce WAL notifications and defer external refreshes during edits.
  // Never apply a snapshot to a different workspace after rapid navigation.
  func checkChanges() {
    dirty = true
    guard !checking, !busy, !loading, sheet.isEmpty, retiring == nil, problem.isEmpty, data != nil
    else { return }
    checking = true
    Task {
      defer { checking = false }
      while dirty && !busy && !loading && sheet.isEmpty && retiring == nil && problem.isEmpty
        && data != nil
      {
        dirty = false
        let request = generation
        let target = workspace
        do {
          guard try await store.version() != cache.version else { continue }
          let next = try await store.load(target, cache: cache)
          guard generation == request, !busy, sheet.isEmpty, retiring == nil else {
            dirty = true
            continue
          }
          install(next, preferred: target)
        } catch { problem = error.localizedDescription }
      }
    }
  }
  func commit(
    _ args: [String], load name: String? = nil, then: @escaping (Receipt) -> Void = { _ in }
  ) {
    guard !busy else { return }
    generation += 1
    loading = false
    busy = true
    let scope = workspace
    Task {
      defer { busy = false }
      do {
        let receipt = try await store.change(scope, args)
        sheet = ""
        do {
          install(try await store.load(name ?? scope, cache: cache), preferred: name ?? scope)
        } catch {
          problem = "Saved. Reload failed. " + error.localizedDescription
          return
        }
        then(receipt)
      } catch { problem = error.localizedDescription }
    }
  }
  func showTopic(_ id: Int) {
    reveal(id)
    query = ""
    filter = topics.first(where: { $0.id == id })?.retired == true ? 1 : 0
    select(id)
  }
  @State var archived = false
  @State var picked: Int?
  @State var subject = ""
  var unfiled: [Capture] { captures.filter { !$0.archived } }
  var queue: [Capture] {
    captures.filter {
      $0.archived == archived
        && (query.isEmpty
          || [$0.entry.value, $0.entry.caption].joined().localizedCaseInsensitiveContains(query))
    }
  }
  var current: Capture? { queue.first { $0.id == picked } ?? queue.first }
  @State var hover = ""
  let sources = ["Outlook", "Slack", "Teams", "Excel"]
  func matchesStatus(_ t: Topic, _ n: Int) -> Bool {
    n == 0 ? !t.retired : n == 1 && t.retired
  }
  @State var selected = 0
  @State var filter = 0
  @State var tab = 0
  @State var query = ""
  @State var sheet = ""
  @State var draft = ""
  @State var kind = "Note"
  @State var editingItem: Entry?
  @FocusState var searching: Bool
  var topic: Topic { topics.first { $0.id == selected } ?? Topic.empty }
  @State var folded: Set<String> = []
  @State var areaDraft = 0
  @State var parentDraft = 0
  @State var moving: Topic?
  @State var dropTarget: String?
  var areas: [Area] { data?.areas ?? [] }
  var outline: TopicOutline {
    TopicOutline(
      topics: filter == 2 ? [] : topics, areas: areas, retired: filter == 1, query: query,
      folded: folded)
  }
  var visible: [Topic] {
    query.isEmpty ? topics.filter { matchesStatus($0, filter) } : outline.matches
  }
  var foldKey: String { "topicOutline.\(workspace)" }
  func saveFolds(_ updated: Set<String>) {
    folded = updated
    UserDefaults.standard.set(Array(updated), forKey: foldKey)
  }
  func toggleFold(_ key: String) {
    saveFolds(folded.symmetricDifference([key]))
  }
  func ancestors(of t: Topic) -> [Topic] {
    var path: [Topic] = []
    var current = t
    while let id = current.parent, let parent = topics.first(where: { $0.id == id }) {
      path.append(parent)
      current = parent
    }
    return path.reversed()
  }
  func reveal(_ id: Int) {
    guard let t = topics.first(where: { $0.id == id }) else { return }
    let keys = ["a\(t.area_id ?? 0)"] + ancestors(of: t).map { "t\($0.id)" }
    saveFolds(folded.subtracting(keys))
  }
  func newTopic(area: Int, parent: Int = 0) {
    present("New topic")
    areaDraft = area
    parentDraft = parent
  }
  func move(_ t: Topic) {
    present("Move topic", t.title)
    moving = t
    areaDraft = t.area_id ?? 0
    parentDraft = t.parent ?? 0
  }
  func place(_ id: Int, area: Int, parent: Int) {
    commit([
      "move", String(id), parent == 0 ? "" : String(parent),
      parent != 0 || area == 0 ? "" : String(area),
    ]) { _ in
      showTopic(id)
    }
  }
  func drop(_ values: [TopicDrag], area: Int, parent: Int = 0) -> Bool {
    guard !busy, sheet.isEmpty, let item = values.first, item.workspace == workspace,
      item.id != parent, topics.contains(where: { $0.id == item.id })
    else { return false }
    place(item.id, area: area, parent: parent)
    return true
  }
  func disclosure(_ key: String, name: String) -> some View {
    let closed = query.isEmpty && folded.contains(key)
    return Button {
      toggleFold(key)
    } label: {
      Image(systemName: closed ? "chevron.right" : "chevron.down")
        .font(.system(size: 10, weight: .semibold)).foregroundStyle(muted)
        .frame(width: 18, height: 24).contentShape(Rectangle())
    }.disabled(!query.isEmpty).accessibilityLabel((closed ? "Expand " : "Collapse ") + name)
  }
  func areaHeader(_ group: TopicGroup) -> some View {
    let area = group.area
    let key = "a\(area.id)"
    return HStack(spacing: 6) {
      disclosure(key, name: area.name)
      Button {
        toggleFold(key)
      } label: {
        HStack(spacing: 7) {
          Image(systemName: area.id == 0 ? "tray" : "folder.fill")
            .foregroundStyle(area.id == 0 ? muted : accent.opacity(0.8))
          Text(area.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
          Text(String(group.count)).font(.caption).monospacedDigit().foregroundStyle(muted)
          Spacer(minLength: 0)
        }.contentShape(Rectangle())
      }.disabled(!query.isEmpty).help(area.name)
      Button {
        newTopic(area: area.id)
      } label: {
        icon("plus").frame(height: 26)
      }.help("New topic in " + area.name).accessibilityLabel("New topic in " + area.name)
      Menu {
        Button("Start area in cmux…") { previewBatch(area.id) }.disabled(
          filter != 0 || group.count == 0)
        if area.id != 0 {
          Button("Rename area…") {
            present("Rename area", area.name)
            areaDraft = area.id
          }
          Button("Remove area…") {
            present("Remove area", area.name)
            areaDraft = area.id
          }
        }
      } label: {
        icon("ellipsis")
      }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
    }.padding(.horizontal, 6).frame(height: 32)
      .background(dropTarget == key ? accent.opacity(0.12) : .clear, in: .rect(cornerRadius: 8))
      .contentShape(Rectangle())
      .dropDestination(for: TopicDrag.self) { items, _ in
        drop(items, area: area.id)
      } isTargeted: {
        dropTarget = $0 ? key : nil
      }
  }
  func topicRow(_ row: TopicGroup.Row) -> some View {
    let t = row.topic
    let key = "t\(t.id)"
    let active = selected == t.id
    return HStack(spacing: 4) {
      if row.hasChildren {
        disclosure(key, name: t.title)
      } else {
        Circle().fill(active ? accent : muted.opacity(0.45)).frame(width: 5, height: 5).frame(
          width: 18)
      }
      Button {
        if !query.isEmpty && !visible.contains(where: { $0.id == t.id }) {
          showTopic(t.id)
        } else {
          select(t.id)
        }
      } label: {
        HStack(spacing: 6) {
          Text(t.title).font(.system(size: 13, weight: active ? .semibold : .regular))
            .lineLimit(2).multilineTextAlignment(.leading).foregroundStyle(active ? accent : ink)
          Spacer(minLength: 0)
          Text("#\(t.id)").font(.system(size: 11)).monospacedDigit().foregroundStyle(muted)
        }.padding(.vertical, 8).frame(minHeight: 33).contentShape(Rectangle())
      }.help("\(t.title) · Updated \(t.age)")
    }.padding(.leading, 4).padding(.trailing, 9)
      .background(
        active ? accent.opacity(0.08) : hover == key ? ink.opacity(0.04) : .clear,
        in: .rect(cornerRadius: 8)
      )
      .onHover { hover = $0 ? key : "" }
      .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(dropTarget == key ? accent : .clear))
      .contentShape(Rectangle())
      .contextMenu {
        Button("New subtopic…") { newTopic(area: t.area_id ?? 0, parent: t.id) }
        Button("Move topic…") { move(t) }
      }
      .draggable(TopicDrag(workspace: workspace, id: t.id)) {
        Text(t.title).padding(10).background(.regularMaterial, in: .rect(cornerRadius: 8))
      }
      .dropDestination(for: TopicDrag.self) { items, _ in
        drop(items, area: 0, parent: t.id)
      } isTargeted: {
        dropTarget = $0 ? key : nil
      }
      .padding(.leading, CGFloat(min(row.depth, 5)) * 14)
      .overlay(alignment: .leading) {
        if row.depth > 0 {
          Rectangle().fill(ink.opacity(0.13)).frame(width: 1).padding(
            .leading, CGFloat(min(row.depth, 5)) * 14 - 2)
        }
      }.padding(.leading, 9)
  }
  var topicList: some View {
    let groups = outline.groups
    return ScrollViewReader { reader in
      ScrollView {
        LazyVStack(spacing: 1) {
          ForEach(groups) { group in
            areaHeader(group).padding(.top, 6)
            ForEach(group.rows) { row in topicRow(row).id(row.id) }
          }
          if groups.isEmpty { Text("No matching topics").foregroundStyle(muted).padding() }
        }.padding(.horizontal, 10).padding(.bottom, 12)
      }.onChange(of: selected, initial: true) { _, id in reader.scrollTo(id) }
    }
  }
  var locationPicker: some View {
    VStack(alignment: .leading, spacing: 12) {
      Picker(
        "Area",
        selection: Binding(
          get: { areaDraft },
          set: {
            areaDraft = $0
            parentDraft = 0
          })
      ) {
        ForEach(areas + [.uncategorized]) { area in Text(area.name).tag(area.id) }
      }
      Picker("Parent", selection: $parentDraft) {
        Text("Top level").tag(0)
        ForEach(
          topics.filter { t in
            (t.area_id ?? 0) == areaDraft && (!t.retired || t.id == parentDraft)
              && t.id != moving?.id && !ancestors(of: t).contains { $0.id == moving?.id }
          }
        ) { t in Text("#\(t.id)  \(t.title)").tag(t.id) }
      }
    }
  }
  func select(_ id: Int) {
    selected = id
    tab = 0
  }
  func present(_ name: String, _ text: String = "") {
    subject = ""
    moving = nil
    areaDraft = 0
    parentDraft = 0
    if name == "Start session" {
      record = 0
      assistant = defaultAssistant
      terminal = defaultTerminal
      resetDirectory()
    }
    sheet = name
    draft = text
    kind = "Note"
    workspaceDefault = false
    relation = "related"
  }
  func icon(_ name: String, _ color: Color = muted) -> some View {
    Image(systemName: name).foregroundStyle(color).frame(width: 17)
  }
  func small(_ label: String) -> some View {
    Text(label.capitalized).font(.system(size: 12, weight: .medium)).foregroundStyle(muted)
  }
  var workspaceName: String { draft.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
  static func nameError(_ name: String, spaces: [String]) -> String? {
    guard name.range(of: "^[a-z0-9_][a-z0-9_-]*$", options: .regularExpression) != nil else {
      return "Use letters, numbers, _ or - and avoid starting with a hyphen."
    }
    return spaces.contains(name) ? "That workspace already exists." : nil
  }
  func switchSpace(_ name: String) {
    if workspace == name && filter != 2 {
      collapsed = false
      return
    }
    if workspace == name {
      showTopic(topics.first(where: { !$0.retired })?.id ?? 0)
    } else {
      generation += 1
      loading = false
      let cached = cache[name]
      activate(name, cached)
      if cached == nil { reload(name) }
    }
  }
  func moveTopic(_ delta: Int) {
    if filter == 2 {
      if let i = queue.firstIndex(where: { $0.id == current?.id }),
        queue.indices.contains(i + delta)
      {
        picked = queue[i + delta].id
      }
      return
    }
    let rows = outline.navigable
    guard !rows.isEmpty else { return }
    let from = rows.firstIndex { $0.id == selected } ?? (delta > 0 ? -1 : rows.count)
    if rows.indices.contains(from + delta) { select(rows[from + delta].id) }
  }
  func focusSearch() {
    collapsed = false
    DispatchQueue.main.async { searching = true }
  }
  func spaceButton(_ i: Int) -> some View {
    let name = spaces[i]
    let active = workspace == name
    let symbols = ["tracker": "square.3.layers.3d", "work": "briefcase", "personal": "house"]
    return Button {
      switchSpace(name)
    } label: {
      Group {
        if let symbol = symbols[name] {
          Image(systemName: symbol)
        } else {
          Text(String(name.prefix(2)).uppercased()).font(.system(size: 14, weight: .bold))
        }
      }
      .font(.system(size: 17, weight: .medium))
      .foregroundStyle(active ? graphite : .white.opacity(0.78)).frame(width: 38, height: 38)
      .background(
        active ? lilac : .white.opacity(hover == name ? 0.16 : 0.06), in: .rect(cornerRadius: 12)
      )
      .overlay(alignment: .leading) {
        if active { Capsule().fill(lilac).frame(width: 3, height: 22).offset(x: -21) }
      }
    }.onHover { hover = $0 ? name : "" }
      .help(name.capitalized + " workspace" + (i < 9 ? "  ⌘\(i+1)" : "")).accessibilityLabel(name)
  }
  var rail: some View {
    VStack(spacing: 14) {
      Button {
        withAnimation(.snappy(duration: 0.24)) { collapsed.toggle() }
      } label: {
        Image(systemName: "sidebar.left").font(.system(size: 17)).frame(width: 38, height: 38)
      }.keyboardShortcut("s", modifiers: [.control, .command]).help("Toggle sidebar  ⌃⌘S")
      Button {
        openInbox()
      } label: {
        VStack(spacing: 4) {
          Image(systemName: filter == 2 ? "tray.fill" : "tray")
            .font(.system(size: 19, weight: .medium))
            .frame(width: 32, height: 24)
            .overlay(alignment: .topTrailing) {
              if !unfiled.isEmpty {
                Text(unfiled.count > 99 ? "99+" : String(unfiled.count))
                  .font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                  .padding(.horizontal, 4).frame(minWidth: 16, minHeight: 16)
                  .background(Color(red: 0.47, green: 0.42, blue: 0.96), in: Capsule())
                  .overlay(Capsule().stroke(graphite, lineWidth: 1.5))
                  .offset(x: 6, y: -6)
              }
            }
          Text("Inbox").font(.system(size: 11, weight: .semibold))
        }.foregroundStyle(filter == 2 ? lilac : .white.opacity(0.85))
          .frame(width: 52, height: 56)
          .background(
            filter == 2 ? .white.opacity(0.12) : hover == "Inbox" ? .white.opacity(0.07) : .clear,
            in: .rect(cornerRadius: 12)
          )
          .contentShape(Rectangle())
      }.onHover { hover = $0 ? "Inbox" : "" }
        .dropDestination(for: String.self) { values, _ in
          guard !busy, sheet.isEmpty, let text = values.first else { return false }
          present("Quick capture", text)
          return true
        }
        .help(workspace.capitalized + " inbox  ⌘I")
        .accessibilityLabel("\(workspace) inbox, \(unfiled.count) unfiled")
      Rectangle().fill(.white.opacity(0.14)).frame(height: 1).padding(.horizontal, 14)
      ScrollViewReader { reader in
        ScrollView {
          VStack(spacing: 14) {
            ForEach(spaces.indices, id: \.self) { i in
              spaceButton(i).id(spaces[i])
            }
            Button {
              present("New workspace")
            } label: {
              Image(systemName: "plus").font(.system(size: 16, weight: .medium))
                .foregroundStyle(hover == "+" ? lilac : .white.opacity(0.65)).frame(
                  width: 38, height: 38
                )
                .background(.white.opacity(hover == "+" ? 0.14 : 0.02), in: .rect(cornerRadius: 12))
                .overlay(
                  RoundedRectangle(cornerRadius: 12).strokeBorder(
                    .white.opacity(0.29), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            }.onHover { hover = $0 ? "+" : "" }.help("New workspace  ⇧⌘N")
              .accessibilityLabel("New workspace").keyboardShortcut(
                "n", modifiers: [.command, .shift])
          }.frame(width: 80)
        }.scrollIndicators(.hidden)
          .onChange(of: workspace) { _, name in reader.scrollTo(name) }
      }
      Spacer(minLength: 0)
      Button {
        present("Keyboard shortcuts")
      } label: {
        Image(systemName: "keyboard").font(.system(size: 17)).foregroundStyle(.white.opacity(0.75))
          .frame(width: 38, height: 38)
      }.keyboardShortcut("/").help("Keyboard shortcuts  ⌘/").accessibilityLabel(
        "Keyboard shortcuts")
    }.foregroundStyle(.white.opacity(0.8)).padding(.vertical, 14).frame(width: 80).background(
      graphite.ignoresSafeArea())
  }
  var shortcuts: some View {
    return VStack(spacing: 12) {
      HStack {
        Text("Keyboard shortcuts").font(.title2.bold())
        Spacer()
        Button("Done") { sheet = "" }.keyboardShortcut(.cancelAction)
      }.padding(.bottom, 6)
      ShortcutRows()
    }.padding(24).frame(width: 420)
  }
  var navigation: some View {
    VStack(spacing: 3) {
      ForEach(0..<2) { n in
        let label = ["Active", "Retired"][n]
        let count = scoped.filter { matchesStatus($0, n) }.count
        Button {
          filter = n
        } label: {
          HStack(spacing: 11) {
            icon(["circle.inset.filled", "archivebox"][n], filter == n ? accent : muted)
            Text(label).fontWeight(.medium)
            Spacer()
            Text(String(count)).font(.system(size: 12, weight: .medium)).monospacedDigit()
              .foregroundStyle(muted)
          }.padding(.horizontal, 12).frame(height: 34)
            .foregroundStyle(filter == n ? accent : ink)
            .background(
              filter == n ? accent.opacity(0.075) : hover == label ? ink.opacity(0.04) : .clear,
              in: .rect(cornerRadius: 8)
            )
            .contentShape(Rectangle())
        }.onHover { hover = $0 ? label : "" }.help(label + "  ⌥\(n+1)")
      }
    }.padding(12)
  }
  var newTopicButton: some View {
    Button {
      present("New topic")
    } label: {
      Label("New topic", systemImage: "plus")
        .font(.system(size: 13, weight: .semibold))
        .padding(.horizontal, 10).frame(height: 30)
        .foregroundStyle(accent)
        .background(accent.opacity(hover == "New topic" ? 0.16 : 0.085), in: .rect(cornerRadius: 8))
        .contentShape(Rectangle())
    }
    .onHover { hover = $0 ? "New topic" : "" }
    .help("New topic  ⌘N")
  }
  var sidebar: some View {
    VStack(spacing: 0) {
      HStack {
        Text(workspace.capitalized).font(.system(size: 20, weight: .semibold)).tracking(-0.45)
          .lineLimit(1).help(workspace)
        Spacer(minLength: 4)
        newTopicButton.fixedSize()
      }.padding(.leading, 20).padding(.trailing, 15).frame(height: 68)
      HStack {
        icon("magnifyingglass")
        TextField(filter == 2 ? "Search inbox" : "Search topics", text: $query).focused($searching)
          .textFieldStyle(.plain).onExitCommand {
            query = ""
            searching = false
          }
        if query.isEmpty {
          Button("⌘F") { focusSearch() }.font(.caption).foregroundStyle(muted).padding(3)
            .background(ink.opacity(0.045), in: .rect(cornerRadius: 4))
        } else {
          Button {
            query = ""
          } label: {
            icon("xmark.circle.fill")
          }
        }
      }.padding(9).background(.white, in: .rect(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(searching ? accent : line)).padding(
          .horizontal, 15)
      navigation
      Divider().padding(.horizontal, 18).padding(.bottom, 8)
      if filter == 2 {
        inboxList
      } else {
        topicList
      }
      Divider()
      HStack {
        Button {
          present("New area")
        } label: {
          Label("New area", systemImage: "folder.badge.plus").font(
            .system(size: 13, weight: .medium)
          ).foregroundStyle(accent)
        }
        Spacer()
        Button {
          previewBatch()
        } label: {
          Label("cmux", systemImage: "terminal").foregroundStyle(accent)
        }.help("Start multiple topics in cmux").disabled(!topics.contains { !$0.retired })
        Button {
          reload()
        } label: {
          icon("arrow.clockwise")
        }.help("Refresh  ⌘R")
      }.padding(15)
    }.frame(width: 280).background(Color(red: 0.966, green: 0.967, blue: 0.976).ignoresSafeArea())
  }
  func row(_ entry: Entry, deleted: Bool = false) -> some View {
    HStack(alignment: .top, spacing: 13) {
      if let source = sources.firstIndex(of: entry.kind) {
        let color = [
          Color(red: 0.13, green: 0.42, blue: 0.77), Color(red: 0.61, green: 0.26, blue: 0.52),
          accent, jade,
        ][source]
        icon(["envelope", "number", "person.2", "tablecells"][source], color)
          .font(.system(size: 15, weight: .medium)).frame(width: 36, height: 36).background(
            color.opacity(0.085), in: .rect(cornerRadius: 10))
      } else {
        icon(
          entry.kind == "Note"
            ? "note.text"
            : entry.kind == "Repository"
              ? "chevron.left.forwardslash.chevron.right"
              : entry.kind == "Reference" ? "link" : "arrow.right.circle",
          entry.kind == "Note" ? muted : accent
        )
        .frame(width: 32, height: 32).background(
          Color.black.opacity(0.035), in: .rect(cornerRadius: 8))
      }
      VStack(alignment: .leading, spacing: 5) {
        Text(entry.url != nil && !entry.caption.isEmpty ? entry.caption : entry.value)
          .font(.system(size: 14, weight: entry.kind == "Note" ? .regular : .medium)).lineSpacing(3)
          .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        let detail =
          entry.url != nil && !entry.caption.isEmpty ? entry.value : entry.caption
        Text(entry.kind + (detail.isEmpty ? "" : "  ·  " + detail)).foregroundStyle(muted)
          .font(.system(size: 12)).lineLimit(expanded == entry.id ? nil : 1)
          .textSelection(.enabled)
        if !detail.isEmpty {
          Button(expanded == entry.id ? "Less" : "Details") {
            expanded = expanded == entry.id ? nil : entry.id
          }
          .font(.caption).foregroundStyle(accent)
        }
      }
      Spacer(minLength: 0)
      if let url = entry.url {
        Link(destination: url) { icon("arrow.up.right", accent) }.help("Open " + url.absoluteString)
      }
      if deleted {
        Button("Restore") { commit(["restoreItem", entry.scope, String(entry.id)]) }
          .foregroundStyle(accent)
      } else {
        Menu {
          Button("Edit…") {
            present("Edit context", entry.value)
            editingItem = entry
            subject = entry.caption
          }
          Button("Copy value") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(entry.value, forType: .string)
          }
          if entry.kind == "File", entry.value.hasPrefix("/") {
            Button("Show in Finder") {
              NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: entry.value)])
            }
          }

        } label: {
          icon("ellipsis")
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        Button {
          retiring = entry
        } label: {
          icon("trash")
        }.help("Delete item").accessibilityLabel("Delete item")
      }
    }.padding(.vertical, 15)
  }
  var historyCount: Int {
    topic.handovers.count + topic.deleted.count + (data?.deletedShared.count ?? 0)
  }
  var history: some View {
    VStack(alignment: .leading, spacing: 12) {
      if historyCount == 0 { Text("No previous handovers or deleted items").foregroundStyle(muted) }
      if !topic.handovers.isEmpty {
        small("Previous handovers")
        ForEach(topic.handovers) { version in
          HStack {
            Text("Replaced " + version.replaced_at + " UTC").font(.caption).foregroundStyle(muted)
            Spacer()
            Button("Restore") {
              commit(["handover", String(selected), String(topic.revision), version.handover])
            }.foregroundStyle(accent)
          }
          Text(version.handover).textSelection(.enabled).fixedSize(
            horizontal: false, vertical: true)
          Divider()
        }
      }
      if !topic.deleted.isEmpty {
        small("Deleted from this topic")
        ForEach(topic.deleted) { row($0, deleted: true) }
      }
      if let items = data?.deletedShared, !items.isEmpty {
        small("Deleted workspace defaults")
        ForEach(items) { row($0, deleted: true) }
      }
    }.padding(.top, 20)
  }
  var detail: some View {
    VStack(spacing: 0) {
      HStack(spacing: 9) {
        let path =
          [workspace.capitalized, topic.area ?? "Uncategorized"] + ancestors(of: topic).map(\.title)
          + ["#\(selected)"]
        Text(path.joined(separator: "  ›  ")).fontWeight(.medium).lineLimit(1).truncationMode(
          .middle
        )
        .help((path + [topic.title]).joined(separator: " › "))
        Spacer()
        if !topic.retired {
          startButton
        }
        Menu {
          Button("New subtopic…") { newTopic(area: topic.area_id ?? 0, parent: selected) }
          Button("Move topic…") { move(topic) }
          Divider()
          Button("Rename topic") { present("Rename topic", topic.title) }
          Button(topic.retired ? "Restore topic" : "Retire topic") {
            let id = selected
            commit([topic.retired ? "restore" : "retire", String(id)]) { _ in showTopic(id) }
          }
        } label: {
          icon("ellipsis.circle").font(.title3)
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
      }.foregroundStyle(muted).padding(.horizontal, 30).frame(height: 68)
      Divider()
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          Text(topic.title).font(.system(size: 31, weight: .semibold)).tracking(-0.85).padding(
            .bottom, 10)
          HStack(spacing: 7) {
            HStack(spacing: 5) {
              Circle().fill(topic.retired ? muted : jade).frame(width: 6, height: 6)
              Text(topic.retired ? "Retired" : "Active").fontWeight(.medium)
            }.foregroundStyle(topic.retired ? muted : jade).padding(.horizontal, 8).padding(
              .vertical, 3
            )
            .background((topic.retired ? muted : jade).opacity(0.09), in: Capsule())
            Text("Updated " + topic.age)
          }.font(.system(size: 12)).foregroundStyle(muted).padding(.bottom, 22)
          VStack(alignment: .leading, spacing: 11) {
            HStack {
              Label("Handover", systemImage: "arrow.turn.up.right").font(
                .system(size: 14, weight: .semibold))
              Spacer()
              Button {
                present("Edit handover", topic.handover)
              } label: {
                Image(systemName: "pencil")
              }.help("Edit handover  ⇧⌘E")
              if !topic.handover.isEmpty {
                Button {
                  commit(["handover", String(selected), String(topic.revision), ""])
                } label: {
                  Image(systemName: "trash")
                }
                .help("Delete handover · Restore from History").accessibilityLabel(
                  "Delete handover")
              }
            }.foregroundStyle(accent)
            Text(
              topic.handover.isEmpty ? "Add a handover to pick up here next time." : topic.handover
            ).font(.system(size: 15)).lineSpacing(4).textSelection(.enabled).fixedSize(
              horizontal: false, vertical: true)
          }.padding(.horizontal, 20).padding(.vertical, 17)
            .background(accent.opacity(0.045), in: .rect(cornerRadius: 12))
            .overlay(alignment: .leading) {
              Capsule().fill(accent.opacity(0.6)).frame(width: 3).padding(.vertical, 16)
            }
          HStack(spacing: 22) {
            ForEach(0..<3) { n in
              Button {
                tab = n

              } label: {
                HStack(spacing: 7) {
                  Text(["Context", "History", "Connections"][n]).fontWeight(
                    tab == n ? .semibold : .medium)
                  Text(
                    String(
                      [
                        topic.entries.count + shared.count, historyCount,
                        topic.related.count,
                      ][n])
                  )
                  .font(.caption.bold()).padding(.horizontal, 6).padding(.vertical, 2)
                  .background(
                    ink.opacity(0.045),
                    in: .rect(cornerRadius: 5))
                }.foregroundStyle(tab == n ? accent : muted).frame(height: 46)
                  .overlay(alignment: .bottom) {
                    if tab == n { Rectangle().fill(accent).frame(height: 2) }
                  }
              }
            }
            Spacer()
            if tab == 2 && topics.count > 1 {
              Button {
                present("Connect topic")
              } label: {
                Label("Connect", systemImage: "link").foregroundStyle(accent)
              }
            }
            if tab == 0 {
              Button {
                present("Add context")
              } label: {
                Label("Add", systemImage: "plus").foregroundStyle(accent)
              }
            }
          }.padding(.top, 20)
          Divider()
          if tab == 0 {
            if !topic.entries.isEmpty {
              small("THIS TOPIC").padding(.top, 22)
              ForEach(topic.entries) { e in
                row(e)
                Rectangle().fill(line).frame(height: 0.5).padding(.leading, 49)
              }
            }
            if !shared.isEmpty {
              small("WORKSPACE DEFAULTS").padding(.top, 22)
              ForEach(shared) { row($0) }
            }
          } else if tab == 1 {
            history
          } else {
            if topic.related.isEmpty {
              Text("No connected topics").foregroundStyle(muted).padding(.top, 20)
            }
            ForEach(topics.filter { topic.related[$0.id] != nil }) { t in
              Button {
                showTopic(t.id)
              } label: {
                HStack {
                  icon("link")
                  Text(t.title)
                  Spacer()
                  Text((topic.related[t.id] ?? "").capitalized + "  ·  #\(t.id)").foregroundStyle(
                    muted)
                }.padding(.vertical, 16)
              }
            }
          }
        }.frame(maxWidth: 790, alignment: .leading).padding(.horizontal, 40).padding(.vertical, 30)
          .frame(maxWidth: .infinity)
      }
    }
  }
  func openInbox() {
    archived = false
    query = ""
    picked = nil
    filter = 2
  }
  var startButton: some View {
    Button {
      present("Start session")
      if filter == 2, let entry = current?.entry {
        subject = entry.caption.isEmpty ? entry.value : entry.caption
      }
    } label: {
      HStack(spacing: 9) {
        Image(systemName: "play.fill").font(.caption)
        Text("Start session").font(.system(size: 14, weight: .semibold))
        Rectangle().fill(.white.opacity(0.24)).frame(width: 1, height: 15)
        Text("⌘↩").font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.85))
      }
    }.buttonStyle(SessionStyle()).keyboardShortcut(.return)
  }
  var inboxList: some View {
    VStack(spacing: 6) {
      HStack {
        small(archived ? "ARCHIVED" : "UNFILED")
        Spacer()
        Button(archived ? "Back to inbox" : "Archive") {
          archived.toggle()
          picked = nil
          query = ""
        }
        .foregroundStyle(accent)
      }.padding(.horizontal, 20).padding(.vertical, 6)
      ScrollView {
        VStack(spacing: 4) {
          ForEach(queue) { item in
            Button {
              picked = item.id
            } label: {
              VStack(alignment: .leading, spacing: 7) {
                Text(item.entry.caption.isEmpty ? item.entry.value : item.entry.caption).font(
                  .system(size: 14, weight: .medium)
                ).lineLimit(2)
                  .foregroundStyle(ink)
                Text(item.entry.kind)
                  .font(.caption).lineLimit(1).foregroundStyle(muted)
              }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
                .modifier(SelectionSurface(selected: current?.id == item.id))
                .contentShape(Rectangle())
            }
          }
        }.padding(.horizontal, 10)
      }
    }
  }
  func file(_ item: Capture, into id: Int?, title: String = "") {
    commit([id == nil ? "promote" : "file", String(item.id), id.map(String.init) ?? title]) {
      receipt in
      if let target = receipt.topic?.id { showTopic(target) }
    }
  }
  var inboxDetail: some View {
    VStack(spacing: 0) {
      HStack(spacing: 10) {
        Text(workspace.capitalized)
        icon("chevron.right").font(.caption)
        Text(archived ? "Archive" : "Inbox")
        Spacer()
        Button {
          present("Quick capture")
        } label: {
          Label("Capture", systemImage: "plus")
        }
        .foregroundStyle(accent).padding(.trailing, 10).help("Quick capture  ⇧⌘I")
        if current != nil && !archived { startButton }
      }.foregroundStyle(muted).padding(.horizontal, 30).frame(height: 68)
      Divider()
      if let item = current {
        ScrollView {
          VStack(alignment: .leading, spacing: 22) {
            Label(
              item.entry.kind,
              systemImage: item.entry.kind == "Outlook" ? "envelope.fill" : "tray.fill"
            )
            .foregroundStyle(accent).fontWeight(.semibold)
            Text(item.entry.caption.isEmpty ? item.entry.value : item.entry.caption)
              .font(.system(size: 25, weight: .semibold)).textSelection(.enabled)
            if let url = item.entry.url {
              Link(item.entry.value, destination: url)
            } else if !item.entry.caption.isEmpty {
              Text(item.entry.value).textSelection(.enabled)
            }
            Divider()
            HStack(spacing: 20) {
              if !archived {
                Button {
                  present(
                    "Promote to topic",
                    item.entry.caption.isEmpty ? item.entry.value : item.entry.caption)
                } label: {
                  Label("New topic", systemImage: "plus.square")
                }
                Button {
                  present("File in topic")
                } label: {
                  Label("File in topic", systemImage: "folder")
                }.disabled(!scoped.contains { !$0.retired })
              }
              Spacer()
              Button {
                commit([archived ? "unarchive" : "archive", String(item.id)]) { _ in
                  picked = nil
                }
              } label: {
                Label(archived ? "Restore" : "Archive", systemImage: "archivebox")
              }
            }.foregroundStyle(ink).buttonStyle(.bordered).controlSize(.regular).padding(.top, 14)
            Divider()
            Label(
              archived
                ? "Restore to file this item."
                : "Start a session to create a topic from this item.", systemImage: "info.circle"
            )
            .foregroundStyle(muted).lineSpacing(3)
          }.frame(maxWidth: 790, alignment: .leading).padding(36).frame(maxWidth: .infinity)
        }
      } else {
        Text(
          query.isEmpty
            ? (archived ? "No archived items" : "Your inbox is clear") : "No matching items"
        )
        .foregroundStyle(muted).frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
  }
  func save() {
    let value = draft.trimmingCharacters(in: .whitespacesAndNewlines)
    switch sheet {
    case "Quick capture":
      let label = subject.trimmingCharacters(in: .whitespacesAndNewlines)
      let isLink = ["http", "https"].contains(URL(string: value)?.scheme?.lowercased())
      commit(["capture", isLink || !label.isEmpty ? "ref" : "note", value, label]) { receipt in
        if let target = receipt.entry?.topic {
          showTopic(target)
        } else {
          openInbox()
          archived = receipt.entry?.archived_at != nil
          picked = receipt.entry?.id
        }
      }
    case "Promote to topic":
      if let item = current { file(item, into: nil, title: value) }
    case "New workspace":
      let name = workspaceName
      guard Self.nameError(name, spaces: spaces) == nil else { return }
      commit(["createWorkspace", name], load: name) { _ in collapsed = false }
    case "New topic":
      commit([
        "create", value, parentDraft == 0 ? "" : String(parentDraft),
        parentDraft != 0 || areaDraft == 0 ? "" : String(areaDraft),
      ]) { result in if let id = result.id { showTopic(id) } }
    case "New area", "Rename area":
      commit(["area", areaDraft == 0 ? "" : String(areaDraft), value]) { _ in
        if filter == 2 { filter = 0 }
        collapsed = false
        query = ""
      }
    case "Remove area": commit(["removeArea", String(areaDraft)])
    case "Move topic":
      if let t = moving { place(t.id, area: areaDraft, parent: parentDraft) }
    case "Rename topic": commit(["rename", String(selected), value])
    case "Edit handover": commit(["handover", String(selected), String(topic.revision), value])
    case "Edit context":
      if let item = editingItem {
        commit(["editItem", item.scope, String(item.id), value, subject])
      }
    case "Add context":
      let prefix = ["context", workspaceDefault ? "" : String(selected)]
      commit(prefix + [kind == "Reference" ? "ref" : kind.lowercased(), value, subject])
    default: break
    }
  }
  @State var workspaceDefault = false
  func chooseDirectory() {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = true
    panel.prompt = "Choose"
    if !directory.isEmpty { panel.directoryURL = URL(fileURLWithPath: directory) }
    if panel.runModal() == .OK, let url = panel.url {
      directory = url.path
      folderNote = "This session only"
    }
  }
  @State var batchIDs: Set<Int> = []
  @State var runningIDs: Set<Int> = []
  @State var batchAssistant: Assistant?
  @State var excludedRecords: Set<Int> = []
  @State var record = 0

  func previewBatch(_ area: Int? = nil) {
    batchAssistant = nil
    directory = ""
    excludedRecords.removeAll()
    let active = topics.filter { !$0.retired }
    runningIDs = Set(active.filter { TerminalSession.runningInCmux($0.id) }.map(\.id))
    batchIDs = Set(active.filter { area == nil || ($0.area_id ?? 0) == area }.map(\.id))
      .subtracting(runningIDs)
    present("Start in cmux")
  }

  func launchBatch(_ plan: CmuxPlan) {
    guard !busy else { return }
    busy = true
    Task {
      defer { busy = false }
      var remaining = [URL]()
      do {
        let app = try SessionTerminal.cmux.resolve()
        var jobs = [(String, String, [CmuxPlan.Tab], [URL])]()
        for group in plan.groups {
          let tabs = group.tabs.filter {
            batchIDs.contains($0.id) && !TerminalSession.runningInCmux($0.id)
          }
          if tabs.isEmpty { continue }
          var files = [URL]()
          for tab in tabs {
            let agent = tab.session.assistant
            guard TerminalSession.locate(agent.binary) != nil else {
              throw TrackerFailure("Install " + agent.rawValue + " first.")
            }
            guard !tab.missing else { throw TrackerFailure("Choose a working folder.") }
            let url = try tab.session.command(cmux: app)
            remaining.append(url)
            files.append(url)
          }
          jobs.append((group.name, try CmuxPlan.layout(files), tabs, files))
        }
        guard !jobs.isEmpty else {
          throw TrackerFailure("The selected topics are already running.")
        }
        for (name, layout, tabs, files) in jobs {
          try await SessionTerminal.openCmux(
            app, ["new-workspace", "--name", name, "--focus", "false", "--layout", layout])
          remaining.removeFirst(files.count)
          batchIDs.subtract(tabs.map(\.id))
        }
        sheet = ""
      } catch {
        for file in remaining { try? FileManager.default.removeItem(at: file) }
        problem = error.localizedDescription
      }
    }
  }

  func resumeChoice(_ id: Int) -> Binding<Bool> {
    Binding(
      get: { !excludedRecords.contains(id) },
      set: { resume in
        if resume { excludedRecords.remove(id) } else { excludedRecords.insert(id) }
      })
  }

  func batchSheet(_ data: WorkspaceData) -> some View {
    let plan = CmuxPlan(
      data: data, executable: store.executable, assistant: batchAssistant ?? defaultAssistant,
      fallback: directory,
      automatic: batchAssistant == nil, excludedRecords: excludedRecords)
    let selectedTabs = plan.tabs.filter { batchIDs.contains($0.id) }
    let available = Set(plan.tabs.map(\.id)).subtracting(runningIDs)
    let choices = plan.tabs.filter { available.contains($0.id) }.compactMap { $0.savedID }.map(
      resumeChoice)
    return VStack(alignment: .leading, spacing: 16) {
      HStack {
        Label("Start in cmux", systemImage: "terminal").font(.title2.bold())
        Spacer()
        Picker("Assistant", selection: $batchAssistant) {
          Text("Auto").tag(nil as Assistant?)
          ForEach(Assistant.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
        }.fixedSize().help(
          "Auto resumes each topic’s last assistant and starts new sessions with "
            + defaultAssistant.rawValue + ".")
      }
      if choices.isEmpty {
        Text("No saved conversations available for this selection.").foregroundStyle(muted)
      } else {
        Toggle("Resume all saved conversations", sources: choices, isOn: \.self)
          .help(
            "Apply to all available conversations. Uncheck Resume on any topic to start fresh."
          )
      }
      HStack {
        Text("One workspace per area · One tab per topic").foregroundStyle(muted)
        Spacer()
        Button(batchIDs == available ? "Clear selection" : "Select all") {
          batchIDs = batchIDs == available ? [] : available
        }
      }
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          ForEach(plan.groups) { group in
            Text(group.name).fontWeight(.semibold).foregroundStyle(accent)
            ForEach(group.tabs) { tab in
              HStack(spacing: 12) {
                Toggle(
                  isOn: Binding(
                    get: { batchIDs.contains(tab.id) },
                    set: { value in
                      if value { batchIDs.insert(tab.id) } else { batchIDs.remove(tab.id) }
                    })
                ) {
                  VStack(alignment: .leading, spacing: 3) {
                    Text(tab.topic.title).lineLimit(1)
                    HStack(spacing: 5) {
                      Text(tab.session.assistant.rawValue).fontWeight(.medium).fixedSize()
                      Text("·")
                      Text(tab.missing ? "Choose a folder below" : tab.session.directory.path)
                        .lineLimit(1).truncationMode(.middle)
                    }.font(.caption).foregroundStyle(muted)
                  }.frame(maxWidth: .infinity, alignment: .leading)
                }.disabled(runningIDs.contains(tab.id))
                if runningIDs.contains(tab.id) {
                  Text("Running").font(.caption).foregroundStyle(muted)
                } else if let id = tab.savedID {
                  Toggle("Resume", isOn: resumeChoice(id))
                    .fixedSize().controlSize(.small)
                    .accessibilityLabel("Resume \(tab.topic.title)")
                    .help("Uncheck to start a fresh conversation for this topic.")
                } else {
                  Text("New").font(.caption).foregroundStyle(muted)
                }
              }
            }
          }
        }.padding(14)
      }.frame(height: 260).background(.white, in: .rect(cornerRadius: 10))
      HStack {
        Label(
          directory.isEmpty ? "For topics without a saved folder" : directory, systemImage: "folder"
        ).lineLimit(1).truncationMode(.middle)
        Spacer()
        Button("Choose…") { chooseDirectory() }
      }
      if Set(selectedTabs.map { $0.session.directory.path }).count < selectedTabs.count {
        Text("Some sessions share a folder. Concurrent edits may conflict.").foregroundStyle(amber)
          .font(.callout)
      }
      HStack {
        Spacer()
        Button("Cancel") { sheet = "" }.keyboardShortcut(.cancelAction)
        Button("Open \(selectedTabs.count) tabs") { launchBatch(plan) }
          .buttonStyle(.borderedProminent).disabled(
            selectedTabs.isEmpty || selectedTabs.contains { $0.missing })
      }.controlSize(.large)
    }.padding(24).frame(width: 550).tint(accent)
  }

  func launch(_ title: String, _ objective: String) {
    guard !busy else { return }
    let source = filter == 2 ? current : nil
    let scope = workspace
    let folder = URL(fileURLWithPath: directory)
    let id = selected
    generation += 1
    loading = false
    busy = true
    Task {
      defer { busy = false }
      var promoted: Int?
      do {
        let targetTerminal = terminal
        let agent = assistant
        let app = try targetTerminal.resolve()
        guard TerminalSession.locate(agent.binary) != nil else {
          throw TrackerFailure(
            "Install \(agent.rawValue) or make \(agent.binary) available on PATH.")
        }
        guard try folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
          throw TrackerFailure("Choose an existing working folder.")
        }
        if let source {
          let result = try await store.change(
            scope, ["promote", String(source.id), title])
          guard let target = result.topic?.id else { throw TrackerFailure("Missing topic ID.") }
          promoted = target
          install(try await store.load(scope, cache: cache), preferred: scope)
          showTopic(target)
        }
        let session = TerminalSession(
          executable: store.executable, directory: folder, workspace: scope,
          topic: promoted ?? id, objective: objective, assistant: agent,
          resume: record == 0 ? nil : record)
        let command = try session.command()
        do {
          try await targetTerminal.open(command, using: app)
        } catch {
          try? FileManager.default.removeItem(at: command)
          throw error
        }
        sheet = ""
      } catch {
        problem = (promoted.map { "Saved as topic #\($0). " } ?? "") + error.localizedDescription
      }
    }
  }
  var sessionSheet: some View {
    let fromInbox = filter == 2
    let title = subject.trimmingCharacters(in: .whitespacesAndNewlines)
    let objective = draft.trimmingCharacters(in: .whitespacesAndNewlines)
    return VStack(alignment: .leading, spacing: 18) {
      HStack(spacing: 12) {
        Image(systemName: "terminal").font(.title2).foregroundStyle(accent)
          .frame(width: 42, height: 42).background(
            accent.opacity(0.09), in: .rect(cornerRadius: 12))
        VStack(alignment: .leading, spacing: 4) {
          Text("Start session").font(.title2.bold())
          Text(
            fromInbox
              ? "New topic from Inbox · " + workspace.capitalized
              : "\(workspace.capitalized)  /  #\(selected)  ·  \(topic.title)"
          )
          .foregroundStyle(muted).lineLimit(2)
        }
      }
      if !fromInbox && !topic.conversations.isEmpty {
        Picker("Conversation", selection: $record) {
          Text("Start fresh").tag(0)
          ForEach(topic.conversations) { saved in
            Text(saved.assistant + " · " + saved.last_used + " UTC").tag(saved.id)
          }
        }.onChange(of: record) { _, id in
          if let saved = topic.conversations.first(where: { $0.id == id }) {
            assistant = saved.assistant == "claude" ? .claude : .codex
            directory = saved.directory
            folderNote = "Original session folder"
          } else {
            assistant = defaultAssistant
            resetDirectory()
          }
        }
      }
      if fromInbox {
        TextField("Topic title", text: $subject).textFieldStyle(.roundedBorder).controlSize(.large)
      }
      VStack(alignment: .leading, spacing: 8) {
        HStack {
          Text("Objective").fontWeight(.semibold)
          Text("Optional").foregroundStyle(muted).font(.callout)
        }
        TextField("What should \(assistant.rawValue) work on?", text: $draft, axis: .vertical)
          .lineLimit(3...5).textFieldStyle(.plain).padding(12)
          .background(.white, in: .rect(cornerRadius: 10))
          .overlay(RoundedRectangle(cornerRadius: 10).stroke(line))
      }
      VStack(alignment: .leading, spacing: 8) {
        HStack {
          Text("Working folder").fontWeight(.semibold)
          Spacer()
          Menu("Folder defaults") {
            Button("Use for \(workspace)") {
              folders.setWorkspace(directory)
              folderNote = "Workspace default saved"
            }
            .disabled(directory.isEmpty)
            if !fromInbox {
              Button("Use for topic #\(selected)") {
                folders.setTopic(directory)
                folderNote = "Topic default saved"
              }
              .disabled(directory.isEmpty)
              Button("Clear topic default") {
                folders.setTopic(nil)
                resetDirectory()
              }
              .disabled(folders.topicPath == nil)
            }
            Button("Clear workspace default") {
              folders.setWorkspace(nil)
              resetDirectory()
            }
            .disabled(folders.workspacePath == nil)
          }.menuStyle(.borderlessButton).fixedSize().disabled(record != 0)
        }
        HStack(spacing: 10) {
          icon("folder", accent)
          VStack(alignment: .leading, spacing: 2) {
            Text(directory.isEmpty ? "Choose a folder to continue" : directory)
              .lineLimit(1).truncationMode(.middle).help(directory)
            if !folderNote.isEmpty { Text(folderNote).font(.caption).foregroundStyle(muted) }
          }
          Spacer()
          Button(directory.isEmpty ? "Choose…" : "Change…") { chooseDirectory() }.disabled(
            record != 0)
        }.padding(.horizontal, 12).frame(height: 54)
          .background(.white, in: .rect(cornerRadius: 10))
          .overlay(RoundedRectangle(cornerRadius: 10).stroke(line))
      }
      VStack(alignment: .leading, spacing: 8) {
        Text("For this session").fontWeight(.semibold)
        HStack(spacing: 18) {
          if record == 0 {
            LaunchOptions(assistant: $assistant, terminal: $terminal)
          } else {
            Text(assistant.rawValue)
            Picker("Terminal", selection: $terminal) {
              ForEach(SessionTerminal.allCases, id: \.self) { Text($0.rawValue) }
            }
          }
        }
      }
      Divider()
      HStack {
        Spacer()
        Button("Cancel") { sheet = "" }.keyboardShortcut(.cancelAction)
        Button(
          fromInbox ? "Create topic and start" : record == 0 ? "Start session" : "Resume session"
        ) { launch(title, objective) }
        .keyboardShortcut(.defaultAction).disabled(
          directory.isEmpty || (fromInbox && title.isEmpty))
      }.controlSize(.large)
    }.padding(24).frame(width: 540).tint(accent)
  }
  var editor: some View {
    VStack(alignment: .leading, spacing: 18) {
      Text(sheet).font(.title2.bold())
      if sheet == "Edit context", let item = editingItem {
        Text(
          item.scope.isEmpty ? "Workspace default · " + item.kind : "Topic context · " + item.kind
        ).foregroundStyle(muted)
        TextField("Annotation (optional)", text: $subject).textFieldStyle(.roundedBorder)
      }
      if sheet == "Add context" {
        Picker("Type", selection: $kind) {
          Text("Note").tag("Note")
          Text("Reference").tag("Reference")
          Text("Repo").tag("Repo")
          Text("File").tag("File")
          Text("Account").tag("Account")
        }.pickerStyle(.segmented)
        TextField("Annotation (optional)", text: $subject).textFieldStyle(.roundedBorder)
        Toggle("Share across this workspace", isOn: $workspaceDefault)
      }
      if sheet == "Quick capture" {
        Text("Save to " + workspace.capitalized + " inbox").foregroundStyle(muted)
        TextField("Paste a message link or write a note", text: $draft, axis: .vertical)
          .lineLimit(2...6).textFieldStyle(.roundedBorder)
        TextField("Optional email subject or link title", text: $subject).textFieldStyle(
          .roundedBorder)
      } else if sheet == "New workspace" {
        TextField("Workspace name", text: $draft).textFieldStyle(.roundedBorder)
        let issue = Self.nameError(workspaceName, spaces: spaces)
        Text(
          workspaceName.isEmpty
            ? "Choose a name like design-team." : issue ?? "Create “\(workspaceName)”."
        )
        .foregroundStyle(workspaceName.isEmpty || issue == nil ? muted : amber)
      } else if sheet == "Remove area" {
        Text(
          "Remove “" + draft
            + "”? Its topics will move to Uncategorized. Subtopics will stay with their parents.")
      } else if sheet == "Move topic" {
        Text(draft).fontWeight(.medium)
        locationPicker
      } else if sheet == "New area" || sheet == "Rename area" {
        TextField("Area name", text: $draft).textFieldStyle(.roundedBorder)
      } else if sheet == "New topic" || sheet == "Promote to topic" {
        TextField("Topic title", text: $draft).textFieldStyle(.roundedBorder)
        if sheet == "New topic" { locationPicker }
      } else {
        TextField("Enter text", text: $draft, axis: .vertical)
          .lineLimit(1...8).textFieldStyle(.roundedBorder)
      }
      HStack {
        Spacer()
        Button("Cancel") { sheet = "" }.keyboardShortcut(.cancelAction)
        Button(
          sheet == "Remove area"
            ? "Remove area"
            : sheet == "Move topic"
              ? "Move" : sheet == "New workspace" ? "Create workspace" : "Save"
        ) { save() }
        .keyboardShortcut(.defaultAction)
        .disabled(
          workspaceName.isEmpty
            || (sheet == "New workspace" && Self.nameError(workspaceName, spaces: spaces) != nil))
      }
    }.padding(26).frame(width: 460)
  }
  @ViewBuilder
  private var mainContent: some View {
    if data == nil {
      startup
    } else if filter == 2 {
      inboxDetail
    } else if visible.contains(where: { $0.id == selected }) {
      detail.id(selected)
    } else {
      VStack(spacing: 14) {
        Image(systemName: "square.stack.3d.up").font(.largeTitle).foregroundStyle(accent)
        Text(workspace.capitalized).font(.title.bold())
        Text(scoped.isEmpty ? "Create your first topic in this workspace." : "No matching topics")
          .foregroundStyle(muted)
        newTopicButton
      }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }

  var body: some View {
    HStack(spacing: 0) {
      // Only the workspace rail needs clearance for the window controls.
      rail
      if !collapsed {
        sidebar.ignoresSafeArea(.container, edges: .top)
          .transition(.move(edge: .leading).combined(with: .opacity))
        Divider().ignoresSafeArea(.container, edges: .top)
      }
      mainContent.ignoresSafeArea(.container, edges: .top)
    }.foregroundStyle(ink).buttonStyle(.plain).tint(accent).background(.white)
      .frame(minWidth: collapsed ? 730 : 980, minHeight: 610)
      .onChange(of: filter) { _, _ in
        if !visible.contains(where: { $0.id == selected }) {
          select(visible.first?.id ?? 0)
        } else {
          tab = 0
        }
      }
      .onChange(of: visible.map(\.id)) { _, _ in
        if !visible.contains(where: { $0.id == selected }) {
          select(outline.navigable.first?.id ?? visible.first?.id ?? 0)
        }
      }
      .disabled(busy)
      .onAppear {
        if data == nil && !loading {
          reload(ProcessInfo.processInfo.environment["TRACKER_WORKSPACE"] ?? lastWorkspace)
        }
      }
      .onReceive(
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
      ) { _ in
        if data != nil { checkChanges() }
      }
      .task(id: data != nil) {
        guard data != nil else { return }
        for await _ in TrackerStore.databaseEvents() {
          if Task.isCancelled { break }
          checkChanges()
        }
      }
      .onChange(of: busy || loading || !sheet.isEmpty || retiring != nil || !problem.isEmpty) {
        _, paused in
        if !paused && dirty { checkChanges() }
      }
      .confirmationDialog(
        "Delete this item? You can restore it from History.",
        isPresented: Binding(get: { retiring != nil }, set: { if !$0 { retiring = nil } }),
        titleVisibility: .visible, presenting: retiring
      ) { item in
        Button("Delete", role: .destructive) {
          commit(["retireItem", item.scope, String(item.id)])
        }
      } message: { item in
        Text(
          (item.scope.isEmpty ? "Workspace default · " : "Topic context · ")
            + item.value)
      }
      .alert("Tracker", isPresented: errorBinding(false)) {
        Button("OK") { problem = "" }
      } message: {
        Text(problem)
      }
      .sheet(isPresented: Binding(get: { !sheet.isEmpty }, set: { if !$0 { sheet = "" } })) {
        Group {
          if sheet == "Keyboard shortcuts" {
            shortcuts
          } else if sheet == "Start in cmux", let data {
            batchSheet(data)
          } else if sheet == "Start session" {
            sessionSheet
          } else if sheet == "File in topic" || sheet == "Connect topic" {
            VStack(alignment: .leading, spacing: 16) {
              Text(sheet).font(.title2.bold())
              if sheet == "Connect topic" {
                Picker("Relation", selection: $relation) {
                  Text("Related").tag("related")
                  Text("Blocked by").tag("blocked-by")
                }.pickerStyle(.segmented)
              }
              ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                  ForEach(
                    scoped.filter { !$0.retired && (sheet != "Connect topic" || $0.id != selected) }
                  ) { t in
                    Button("#" + String(t.id) + "  " + t.title) {
                      if sheet == "Connect topic" {
                        commit(["link", String(selected), relation, String(t.id)])
                      } else if let item = current {
                        file(item, into: t.id)
                      }
                    }.foregroundStyle(accent)
                  }
                }.frame(maxWidth: .infinity, alignment: .leading)
              }.frame(height: 190)
              Button("Cancel") { sheet = "" }.keyboardShortcut(.cancelAction)
            }.padding(24).frame(width: 420)
          } else {
            editor
          }
        }.disabled(busy).interactiveDismissDisabled(busy)
          .alert("Tracker", isPresented: errorBinding(true)) {
            Button("OK") { problem = "" }
          } message: {
            Text(problem)
          }
      }
      .focusedSceneValue(\.trackerActions, sheet.isEmpty && !busy && data != nil ? actions : nil)
      .preferredColorScheme(.light)
  }
  func errorBinding(_ editing: Bool) -> Binding<Bool> {
    Binding(
      get: { !problem.isEmpty && editing == !sheet.isEmpty }, set: { if !$0 { problem = "" } })
  }
  var startup: some View {
    VStack {
      if busy || loading {
        ProgressView("Opening Tracker…")
      } else {
        Button("Retry loading") { reload() }
      }
    }.frame(maxWidth: .infinity, maxHeight: .infinity)
  }
  var actions: TrackerActions {
    TrackerActions(
      spaces: spaces, hasTopic: selected != 0,
      refresh: { reload() }, create: { present("New topic") }, search: focusSearch,
      inbox: openInbox, capture: { present("Quick capture") },
      switchSpace: switchSpace, move: moveTopic,
      filter: {
        filter = $0
        collapsed = false
      },
      tab: {
        tab = $0

      },
      edit: { present("Edit handover", topic.handover) },
      add: {
        tab = 0
        present("Add context")
      })
  }
}

struct TrackerActions {
  let spaces: [String]
  let hasTopic: Bool
  let refresh, create, search, inbox, capture: () -> Void
  let switchSpace: (String) -> Void
  let move, filter, tab: (Int) -> Void
  let edit, add: () -> Void
}
struct ActionKey: FocusedValueKey {
  typealias Value = TrackerActions
}
extension FocusedValues {
  var trackerActions: TrackerActions? {
    get { self[ActionKey.self] }
    set { self[ActionKey.self] = newValue }
  }
}
struct TrackerCommands: Commands {
  @FocusedValue(\.trackerActions) var actions
  var body: some Commands {
    CommandGroup(replacing: .newItem) {
      Button("New Topic") { actions?.create() }.keyboardShortcut("n").disabled(actions == nil)
    }
    CommandMenu("Tracker") {
      Button("Refresh") { actions?.refresh() }.keyboardShortcut("r")
      Button("Inbox") { actions?.inbox() }.keyboardShortcut("i")
      Button("Quick Capture") { actions?.capture() }.keyboardShortcut(
        "i", modifiers: [.command, .shift])
      Button("Search") { actions?.search() }.keyboardShortcut("f")
      Button("Previous Topic") { actions?.move(-1) }.keyboardShortcut(.upArrow, modifiers: .option)
      Button("Next Topic") { actions?.move(1) }.keyboardShortcut(.downArrow, modifiers: .option)
      Divider()
      Group {
        Button("Edit Handover") { actions?.edit() }.keyboardShortcut(
          "e", modifiers: [.shift, .command])
        Button("Add Context") { actions?.add() }.keyboardShortcut(
          "a", modifiers: [.shift, .command])
        ForEach(0..<3) { i in
          Button(["Context", "History", "Connections"][i]) { actions?.tab(i) }
            .keyboardShortcut(
              KeyEquivalent(Character(String(i + 1))), modifiers: [.option, .command])
        }
      }.disabled(actions?.hasTopic != true)
      Divider()
      ForEach(0..<2) { i in
        Button(["Active Topics", "Retired Topics"][i]) { actions?.filter(i) }
          .keyboardShortcut(KeyEquivalent(Character(String(i + 1))), modifiers: .option)
      }
      Divider()
      ForEach(Array((actions?.spaces ?? []).prefix(9).enumerated()), id: \.offset) { i, name in
        Button(name.capitalized) { actions?.switchSpace(name) }
          .keyboardShortcut(KeyEquivalent(Character(String(i + 1))))
      }
    }
  }
}

@main
struct TrackerDesktop: App {
  var body: some Scene {
    Window("Tracker", id: "tracker") {
      Panel().onAppear { NSApp.activate(ignoringOtherApps: true) }
    }.windowStyle(.hiddenTitleBar).defaultSize(width: 1140, height: 815).commands {
      TrackerCommands()
    }
    Settings { SessionSettings() }
  }
}
