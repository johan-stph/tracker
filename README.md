# Tracker

A local topic tracker for work that spans multiple repositories and short-lived coding sessions. Keep the links, the reasoning behind them and a handover. Let the agent look up live external state when needed.

## Native Mac app

Build on macOS with Rust and the Swift command line tools. The desktop app links the Rust engine directly through a small C interface in `mac/bridge`. The bundled CLI is used only to launch interactive assistant sessions. It uses the same local database as the terminal CLI, normally in `~/.tracker`. The app adds inbox tables on first open and keeps existing topics intact.

```sh
./mac/build.sh
open dist/Tracker.app
```

You can copy the entire app to Applications. This local build is ad hoc signed.

- **Settings** (⌘,) has a **Sessions** tab for choosing your default assistant (Codex or Claude Code) and terminal (Terminal, Ghostty or cmux). The **Shortcuts** tab lists keyboard commands. Install and sign in to the selected assistant CLI first. For cmux, start the app and allow CLI access from outside cmux.
- **Start session** (⌘↩) opens the selected assistant in your project folder. Enter an optional objective and change the assistant or terminal for this session without affecting your defaults. Choose a folder for this session or use **Folder defaults** to save or clear a workspace or topic folder. Topic folders take precedence. Existing remembered workspace folders remain defaults. Inbox sessions use the workspace folder.
- **Quick capture** (⇧⌘I) saves a note or pasted message link. **Inbox** (⌘I) lets you file, archive, or promote an item. Starting from the inbox creates the topic before launching the session. If launch fails after promotion, retry from that topic.
- Use ⇧⌘N for a workspace, ⌘N for a topic, ⌘F for search, and ⌘/ for more shortcuts. The first visit loads a workspace on a background actor. Subsequent switches use an in-memory cache. Tracker watches SQLite’s write-ahead log and checks the connection’s data version on notifications and app activation. External commits invalidate cached workspaces and refresh the current view after any open editor closes. ⌘R forces a refresh.
- Agent updates save immediately. Use the item menu to edit context or the trash button to delete it. Open **History** to restore deleted topic items, workspace defaults or previous handovers. Restoring a workspace default affects the whole workspace. Open Connections to link topics.
- Run `./mac/test.sh` after building to exercise the linked engine, cache, external CLI writes and session command in an isolated database with simulated Codex and Claude Code executables. Run `cargo test --workspace --locked` for the Rust tests.

## Areas and subtopics

Use **New area** at the bottom of the sidebar to create groups such as UI, Core Logic and Infrastructure. Click **+** beside an area to create a topic there. Right-click a topic for **New subtopic** or **Move topic**. Drag a topic onto a folder to make it a top-level topic in that area, or onto another topic to nest it. The entire branch moves together.

Tracker remembers collapsed branches per workspace. Search temporarily expands paths to matching topics. Option–Up and Option–Down follow the visible results. Active children remain visible if their parent is retired. Removing an area puts its topics in Uncategorized and preserves their hierarchy.

```sh
tracker -w work area create "UI"
tracker -w work area list
# Substitute the IDs returned by the preceding commands
tracker -w work create "Settings redesign" --area 1
tracker -w work create "Appearance" --parent 7
tracker -w work move 8 --area 1
tracker -w work move 8 --parent 7
tracker -w work move 8 --ungrouped
```

The MCP tools `areas`, `create_area`, `create_topic` and `move_topic` use the same workspace and topic IDs.

## Batch sessions and resume

In the sidebar, click **cmux** for a workspace preview or choose **Start area in cmux** in an area menu. Review the selected topics, assistant and working folders before opening tabs. Each selected area gets its own new cmux workspace. Each selected active topic gets one terminal. New sessions send the default Tracker objective and can consume assistant usage. Separate worktrees are recommended for simultaneous edits to the same repository.

- Tracker skips running topics launched through this version of Tracker in cmux. It does not detect independently launched agents.
- **Auto** resumes the most recent saved conversation on each topic with its original assistant. Fresh sessions use your default assistant. Pick Codex or Claude Code to limit the batch to one assistant.
- **Resume all saved conversations** toggles every eligible row. Uncheck **Resume** on an individual topic to start it fresh while keeping its tab selected. The left checkbox controls whether the tab opens. Choices reset when the preview reopens.
- With resume enabled, each topic uses the latest recorded conversation for the chosen assistant in its original folder. A topic without a matching record starts fresh. The preview marks these **New**. Topic and workspace defaults take precedence over the fallback folder for new sessions.
- To choose a specific record or start fresh, open **Start session** on an individual topic. From the CLI, run `tracker -w work sessions 7` and use the returned record ID in `tracker -w work start --assistant codex 7 --resume 3` from the saved directory.
- Tracker stores local session metadata, including provider IDs and paths, in its database and backups. Conversations stay with their provider. A saved ID requires the original provider history to remain available. A failed resume never silently starts a replacement.
- Codex capture requires the first Tracker context read to receive the launch environment and CODEX_THREAD_ID. Claude Code uses a generated UUID saved after a successful exit. Forced termination can prevent capture. Existing conversations from earlier Tracker versions are not imported.

## Install

### Cargo

From this checkout, use Rust 1.85+ and a linkable SQLite 3.35+ library. On macOS use the Command Line Tools. Debian-based systems need libsqlite3-dev.

```sh
cargo install --path cli --locked
cargo install --path mcp --locked
```

Cargo normally puts the binaries in ~/.cargo/bin. Skip the second command if you only need the CLI.

### Homebrew

For the native app, CLI and MCP server on Apple Silicon with macOS 15 or newer, use the desktop cask. The cask depends on the CLI formula and shares its local store.

```sh
# Skip the tap command if already tapped.
brew tap johan-stph/tracker https://github.com/johan-stph/tracker.git
brew update
brew install --cask johan-stph/tracker/tracker-desktop
open -a Tracker
```

The desktop build is ad hoc signed and has not been notarized by Apple. macOS may block the first launch. To build from source instead, see the Mac instructions above.

For just the CLI and MCP server run `brew install johan-stph/tracker/tracker` after tapping. If the formula is already installed, update it with `brew upgrade johan-stph/tracker/tracker`. Update the app with `brew upgrade --cask johan-stph/tracker/tracker-desktop`. On other platforms use Cargo.

### Codex skill

`tracker start` includes the skill automatically. To also make it discoverable in independent sessions, run this after either install.

```sh
tracker skill install
```

This writes to `$CODEX_HOME/skills/tracker/SKILL.md` or `~/.codex/skills/tracker/SKILL.md`. Repeated installs leave identical files alone. If the file differs, move it aside before reinstalling.

For command completion run `source <(tracker completions zsh)` after compinit, or use bash in place of zsh.

## Capture now, organize later

Each workspace has an inbox. Save a stable message link and a short subject, or a note. Unfiled items stay out of topic context and workspace defaults. Tracker does not read or modify the mailbox.

```sh
tracker -w work inbox add ref 'https://mail.example/message/42' 'Pilot roster' --json
tracker -w work inbox add note 'Check the training schedule' --json
tracker -w work inbox --json
```

Use the returned entry ID. For example, promote entry 1 to a new topic, then start a session using the returned topic ID (shown here as 7).

```sh
tracker -w work inbox promote 1 'Berlin pilot' --json
tracker -w work start 7 'Review the roster and identify missing approvals' --json
```

Use `inbox file 2 7` to attach entry 2 to existing active topic 7 instead. Filing and promotion are atomic. Use `inbox archive 2`, `inbox list --archived` and `inbox restore 2` to set an item aside and bring it back.

For a mail rule or local shortcut, pass the link and subject as separate arguments. Repeating an exact reference in the same workspace returns the original entry with `created: false`, even after archival or filing. Its `topic` field identifies the destination if filed. Notes can repeat. Avoid credentials and private message bodies.

## Track a ticket from a terminal

```sh
tracker workspace create work
export TRACKER_WORKSPACE=work
tracker workspace add repo https://github.com/acme/backend 'API service'
tracker workspace add account acme-dev 'GitHub username'
tracker track https://example.atlassian.net/browse/AUTH-123 'Token migration'
tracker track AUTH-123
tracker list
```

The first ticket in an empty store gets ID 1. Substitute the returned IDs below. Use `-w work` before the command to override the shell's workspace. The fallback is `other`. There is no global switch that could redirect another terminal. Use lowercase workspace names.

```sh
tracker add 1 note 'Legacy clients still use v1'
tracker add 1 ref https://github.com/acme/backend/pull/42 'Prior attempt'
tracker create 'Check legacy clients' --parent 1
tracker link 1 blocked-by 2
tracker context 1 --json
tracker start 1 'Investigate the gateway' --dry-run
tracker start 1 'Investigate the gateway'
tracker start --assistant claude 1 'Review the fix'
```

Start runs Codex by default or Claude Code with `--assistant claude` in the current terminal and working directory with embedded capture instructions. The agent retrieves context by ID. The CLI needs write access to TRACKER_HOME, including for SQLite initialization. Start respects the selected assistant’s existing permissions. For sandboxed sessions use a writable local data directory or a separately configured MCP process. Keep tracker data outside version control.

## Save and resume

```sh
tracker show 1
# Use the revision from topic.revision (here 0)
tracker handover 1 0 'Ask Andreas about rollout before deploying'
tracker show 1 --history
tracker search AUTH-123 --all-workspaces
tracker retire 1 'Delivered'
tracker list --all
tracker restore 1
```

Use `edit-item TOPIC ITEM VALUE [ANNOTATION]` to replace an item's text and annotation. Omitting the annotation clears it. Use `retire-item TOPIC ITEM` to soft-delete and `restore-item TOPIC ITEM` to undo. For defaults, replace the topic ID with the `workspace` command prefix, for example `workspace restore-item ITEM`. Editing a context item replaces its contents in place. History keeps deleted items and earlier handovers from the first time this build opens the database. A stale handover revision requires reading the topic again before saving.

Older proposals remain unconfirmed. The CLI still supports `pending`, `approve` and `reject` for those records. The Mac app no longer displays the queue. New sessions use direct writes.

Ticket matching uses the key from Jira /browse/ URLs within one workspace, including retired topics. Different Jira hosts with identical keys can collide. Check the returned pointers before continuing. Use `create` and `add ID ref POINTER` to deliberately share a reference. Search uses literal substrings in topic titles, handovers and active items. It does not index file contents. Links and hierarchy stay within a workspace.

## Storage

Data defaults to ~/.tracker. Override TRACKER_HOME with an absolute path. `tracker findings 1` prints the topic's directory for ordinary files. Omit the ID for shared files. Context lists filenames without loading file contents. Use `add 1 file PATH 'Explanation'` for an external file. Account items are plain text profile hints. Never enter secrets. Workspaces provide logical filtering within a shared local database. Use separate data roots and OS permissions for stronger isolation.

Run `tracker backup /path/to/new-directory` to snapshot SQLite and copy managed workspace files. Pause file edits during backup. External links and symlinks are excluded. Test a restore by setting TRACKER_HOME to the backup and running `tracker workspace list`.

## Interfaces

- **engine/** contains workspace rules, SQLite storage, migrations, context assembly, history and backups. Its SQLite FFI is confined to db.rs.
- **cli/** builds tracker. Use --json for automation. Errors go to stderr with nonzero exit.
- **mcp/** builds tracker-mcp, a stdio server pinned to TRACKER_WORKSPACE at startup. Tools include topics, search, context, track, add and handover. The write tools save directly. Configure the workspace before starting the process.
- **skills/tracker/** teaches Codex when and how to capture context. Capture depends on agent behavior.

Example MCP client configuration for a workspace that already exists, using an absolute executable path.

```toml
[mcp_servers.tracker]
command = "/absolute/path/to/tracker-mcp"
env = { TRACKER_WORKSPACE = "work" }
```

## Verify

```sh
cargo fmt --all -- --check
cargo clippy --workspace --all-targets --locked -- -D warnings
cargo test --workspace --locked
```

## Publish a release

Set the workspace version in Cargo.toml, update Cargo.lock and commit both on main. Push main first so GitHub sees the workflow before the tag push. Substitute the new version below.

```sh
git push origin main
git tag -a v0.4.0 -m "Tracker 0.4.0"
git push origin refs/tags/v0.4.0
```

The Release workflow checks that the tag matches the CLI version and belongs to main. It tests and packages the CLI pair and native app on an Apple Silicon runner, creates a GitHub Release, verifies both downloaded archives against their SHA-256 files and updates Formula/tracker.rb and Casks/tracker-desktop.rb on main using the [Contents API](https://docs.github.com/en/rest/repos/contents#create-or-update-file-contents). Edit the templates in release/ for future changes. The workflow token needs contents write access and permission to update main. No additional repository secret is needed.

After a successful run, use `git pull --ff-only` to pick up both tap commits. If the tap update fails after publication, correct the permissions and rerun the workflow. It reuses the existing assets. For local checks run `python3 -B -m unittest release.test_publish` and, on Apple Silicon, `bash release/package.sh`. Local packaging writes to target/dist without publishing.

To retry an existing tag without moving it, dispatch the workflow from main. It checks out and builds the requested tag, including its release scripts.

```sh
gh workflow run release.yml --ref main -f tag=v0.4.0
```
