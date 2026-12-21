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
- **Start session** (⌘↩) opens the selected assistant in your project folder. Enter an optional objective and change the assistant or terminal for this session without affecting your defaults. Choose a folder for this session or use **Folder defaults** to save or clear a workspace or topic folder. Topic folders take precedence. Existing remembered workspace folders remain defaults. Sessions started after review use the destination topic’s folder defaults.
- **Quick capture** (⇧⌘I in Tracker or ⌃⇧⌘I from another app while Tracker is running) accepts a whole pasted thread. Press ⌘↩ to save. Open **Inbox** (⌘I) to review suggestions and **People** to edit contacts and relationships.
- Use ⇧⌘N for a workspace, ⌘N for a topic, ⌘F for search, and ⌘/ for more shortcuts. The first visit loads a workspace on a background actor. Subsequent switches use an in-memory cache. Tracker watches SQLite’s write-ahead log and checks the connection’s data version on notifications and app activation. External commits invalidate cached workspaces and refresh the current view after any open editor closes. ⌘R forces a refresh.
- Agent updates save immediately. Use the item menu to edit context or the trash button to delete it. Open **History** to restore deleted topic items, workspace defaults or previous handovers. Restoring a workspace default affects the whole workspace. Open Connections to link topics.
- Run `./mac/test.sh` after building to exercise the linked engine, cache, external CLI writes and session command in an isolated database with simulated Codex and Claude Code executables. Run `cargo test --workspace --locked` for the Rust tests.

## Nested areas and topics

Areas organize work. Each area can contain topics and other areas. Only topics have sessions. Use **New area** for a top-level area or choose **New subarea** in an area's menu. Use **Edit area** to rename it or change its parent. Click **+** beside an area to create a topic there. Drag a topic onto a folder or choose **Move topic**.

Search expands the paths to matching topics. An area's count includes its descendants. Before removing an area, move or remove its subareas. Its remaining topics move to Uncategorized.

Tracker uses UUIDv7 strings for record IDs. The app shows titles and area paths. Substitute the IDs returned by the CLI for the uppercase placeholders below.

```sh
tracker -w work area create "UI"
tracker -w work area create "Settings" --parent UI_ID
tracker -w work area list
tracker -w work create "Appearance" --area SETTINGS_ID
tracker -w work area move SETTINGS_ID --root
tracker -w work area move SETTINGS_ID --parent UI_ID
tracker -w work move TOPIC_ID --area UI_ID
tracker -w work move TOPIC_ID --ungrouped
```

The MCP tool `create_area` accepts an optional `parent` area ID. Use `area` with `create_topic` or `move_topic`.

### Upgrading from numeric IDs

Close older clients and back up your data using the old CLI before opening the new build. The first open upgrades the database in a single transaction. Older builds cannot open the upgraded store. Update the desktop app, CLI and MCP server together. Refresh saved IDs in scripts using `list --all`, `area list` and `context`. Existing agent threads may still refer to old IDs.

Each former parent becomes an area. Its original record stays in Retired to preserve notes, links, history and sessions. Existing findings directories retain their paths.

## Batch sessions and resume

In the sidebar, click **cmux** for a workspace preview or choose **Start area in cmux** in an area menu. Review the selected topics, assistant and working folders before launching. Each area with selected topics gets a cmux workspace group named for the Tracker workspace and full area path. Selecting a parent area includes its subareas. Each selected active topic opens in its own workspace named after the topic. The group header is a cmux-generated anchor and runs no assistant. Subsequent batches reuse the area group. This requires cmux with `workspace-group create --external-id` and `new-workspace --group` support. New sessions send the default Tracker objective and can consume assistant usage. Separate worktrees are recommended for simultaneous edits to the same repository.

- Tracker skips running topics launched through this version of Tracker in cmux. It does not detect independently launched agents.
- **Auto** resumes the most recent saved conversation on each topic with its original assistant. Fresh sessions use your default assistant. Pick Codex or Claude Code to limit the batch to one assistant.
- **Resume all saved conversations** toggles every eligible row. Uncheck **Resume** on an individual topic to start it fresh while keeping its workspace selected. The left checkbox controls whether the workspace opens. Choices reset when the preview reopens.
- With resume enabled, each topic uses the latest recorded conversation for the chosen assistant in its original folder. A topic without a matching record starts fresh. The preview marks these **New**. Topic and workspace defaults take precedence over the fallback folder for new sessions.
- To choose a specific record or start fresh, open **Start session** on an individual topic. From the CLI, run `tracker -w work sessions TOPIC_ID` and use the returned record ID in `tracker -w work start --assistant codex TOPIC_ID --resume RECORD_ID` from the saved directory.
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

Desktop captures appear in a global inbox. Copy text from Outlook or another app and paste into Quick Capture. The shortcut does not inspect the clipboard. Tracker retains the original text locally, including after filing, in the searchable Archive. Avoid pasting secrets.

**Search workspaces** starts with the active workspace and remembers the selection. Clear all workspaces to save locally without analysis. Otherwise, a background Codex CLI run receives the paste, subject, and selected workspaces’ area paths, active topic titles and IDs, references, and linked names, emails and roles. It uses Codex sign-in regardless of the interactive session default. The run is ephemeral and read-only. If it fails or is interrupted, retry from the inbox or file manually.

When a capture is clearly unrelated to the searched workspaces, Codex can propose a new workspace with a name and reason. Uncertain matches stay unassigned even if only one workspace was searched. Choose **New workspace** manually or edit a suggestion, then confirm **Create workspace and file** to create the workspace and its first topic together. Use **Analyze again** to revisit an earlier suggestion with the original search scope.

Review the destination, summary and next steps before accepting. A capture goes to one existing or new topic. Only the reviewed summary and next steps become a topic note. Archive informational items directly. **Accept and start session** opens session setup after filing.

**People** stores names, comma-separated addresses, preferred languages, greetings and shared notes. Review suggested contacts separately or add them manually. Give each workspace, area or topic relationship its own role. Topic context includes contacts from that workspace, its ancestor areas and the topic itself. Details are shared across all scopes linked to that person. To link someone to a newly created topic, open the archived capture after filing or edit the relationship in People.

The CLI continues to use workspace inboxes. These entries appear beside global captures when their workspace is selected. Save a stable message link and a short subject, or a note. Unfiled items stay out of topic context and workspace defaults. Tracker does not read or modify the mailbox.

```sh
tracker -w work inbox add ref 'https://mail.example/message/42' 'Pilot roster' --json
tracker -w work inbox add note 'Check the training schedule' --json
tracker -w work inbox --json
```

Promote the returned entry to a new topic and use its ID to start a session.

```sh
tracker -w work inbox promote ENTRY_ID 'Berlin pilot' --json
tracker -w work start TOPIC_ID 'Review the roster and identify missing approvals' --json
```

Use `inbox file ENTRY_ID TOPIC_ID` to attach an entry to an existing active topic instead. Filing and promotion are atomic. Use `inbox archive ENTRY_ID`, `inbox list --archived` and `inbox restore ENTRY_ID` to set an item aside and bring it back.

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

Substitute the returned IDs below. Use `-w work` before the command to override the shell's workspace. The fallback is `other`. There is no global switch that could redirect another terminal. Use lowercase workspace names.

```sh
tracker add TOPIC_ID note 'Legacy clients still use v1'
tracker add TOPIC_ID ref https://github.com/acme/backend/pull/42 'Prior attempt'
tracker create 'Check legacy clients'
tracker link TOPIC_ID blocked-by OTHER_TOPIC_ID
tracker context TOPIC_ID --json
tracker start TOPIC_ID 'Investigate the gateway' --dry-run
tracker start TOPIC_ID 'Investigate the gateway'
tracker start --assistant claude TOPIC_ID 'Review the fix'
```

Start runs Codex by default or Claude Code with `--assistant claude` in the current terminal and working directory with embedded capture instructions. The agent retrieves context by ID. The CLI needs write access to TRACKER_HOME, including for SQLite initialization. Start respects the selected assistant’s existing permissions. For sandboxed sessions use a writable local data directory or a separately configured MCP process. Keep tracker data outside version control.

## Save and resume

```sh
tracker show TOPIC_ID
# Use the revision from topic.revision (here 0)
tracker handover TOPIC_ID 0 'Ask Andreas about rollout before deploying'
tracker show TOPIC_ID --history
tracker search AUTH-123 --all-workspaces
tracker retire TOPIC_ID 'Delivered'
tracker list --all
tracker restore TOPIC_ID
```

Use `edit-item TOPIC ITEM VALUE [ANNOTATION]` to replace an item's text and annotation. Omitting the annotation clears it. Use `retire-item TOPIC ITEM` to soft-delete and `restore-item TOPIC ITEM` to undo. For defaults, replace the topic ID with the `workspace` command prefix, for example `workspace restore-item ITEM`. Editing a context item replaces its contents in place. History keeps deleted items and earlier handovers from the first time this build opens the database. A stale handover revision requires reading the topic again before saving.

Older proposals remain unconfirmed. The CLI still supports `pending`, `approve` and `reject` for those records. The Mac app no longer displays the queue. New sessions use direct writes.

Ticket matching uses the key from Jira /browse/ URLs within one workspace, including retired topics. Different Jira hosts with identical keys can collide. Check the returned pointers before continuing. Use `create` and `add ID ref POINTER` to deliberately share a reference. Search uses literal substrings in topic titles, handovers and active items. It does not index file contents. Links and hierarchy stay within a workspace.

## Storage

Data defaults to ~/.tracker. Override TRACKER_HOME with an absolute path. `tracker findings TOPIC_ID` prints the topic's directory for ordinary files. Omit the ID for shared files. Context lists filenames without loading file contents. Use `add TOPIC_ID file PATH 'Explanation'` for an external file. Account items are plain text profile hints. Never enter secrets. Workspaces provide logical filtering within a shared local database. Use separate data roots and OS permissions for stronger isolation.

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
