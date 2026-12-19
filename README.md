# Tracker

A local topic tracker for work that spans multiple repositories and short-lived Codex sessions. Keep the links, the reasoning behind them and a handover. Let the agent look up live external state when needed.

## Install

### Cargo

From this checkout, use Rust 1.85+ and a linkable SQLite 3.35+ library. On macOS use the Command Line Tools. Debian-based systems need libsqlite3-dev.

```sh
cargo install --path cli --locked
cargo install --path mcp --locked
```

Cargo normally puts the binaries in ~/.cargo/bin. Skip the second command if you only need the CLI.

### Homebrew

After the first successful release, the [private tap](https://docs.brew.sh/Taps) installs both prebuilt Apple Silicon binaries. The binaries use macOS SQLite. Git needs HTTPS access to this repository. Homebrew needs a token with read access to repository contents for the [private release asset](https://docs.github.com/en/rest/releases/assets#get-a-release-asset). The examples use your existing GitHub CLI login for one command at a time.

```sh
# Skip the tap command if already tapped.
brew tap johan-stph/tracker https://github.com/johan-stph/tracker.git
brew update
HOMEBREW_GITHUB_API_TOKEN="$(gh auth token)" brew install johan-stph/tracker/tracker
```

For later versions use `HOMEBREW_GITHUB_API_TOKEN="$(gh auth token)" brew upgrade johan-stph/tracker/tracker`. If you installed the old HEAD build, uninstall that formula before switching. Without a published release or on other platforms use Cargo.

### Codex skill

`tracker start` includes the skill automatically. To also make it discoverable in independent sessions, run this after either install.

```sh
tracker skill install
```

This writes to `$CODEX_HOME/skills/tracker/SKILL.md` or `~/.codex/skills/tracker/SKILL.md`. Repeated installs leave identical files alone. If the file differs, move it aside before reinstalling.

For command completion run `source <(tracker completions zsh)` after compinit, or use bash in place of zsh.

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
```

Start runs Codex in the current terminal and working directory with embedded capture instructions. The agent retrieves context by ID. The CLI needs write access to TRACKER_HOME, including for SQLite initialization. Start respects existing Codex permissions. For sandboxed sessions use a writable local data directory or a separately configured MCP process. Keep tracker data outside version control.

## Review and resume

```sh
tracker propose 1 handover 'Ask Andreas about rollout before deploying'
tracker pending
tracker approve 1
tracker show 1
tracker search AUTH-123 --all-workspaces
tracker retire 1 'Delivered'
tracker list --all
tracker restore 1
```

Approval and rejection accept multiple proposal IDs in one transaction. If a handover has changed since a proposal was recorded, reject the obsolete proposal and submit a fresh one. Use `tracker retire-item TOPIC ITEM` for outdated notes and references. Use `show ID --history` to include retired items. Direct CLI changes take effect immediately.

Ticket matching uses the key from Jira /browse/ URLs within one workspace, including retired topics. Different Jira hosts with identical keys can collide. Check the returned pointers before continuing. Use `create` and `add ID ref POINTER` to deliberately share a reference. Search uses literal substrings in topic titles, handovers and active items. It does not index file contents. Links and hierarchy stay within a workspace.

## Storage

Data defaults to ~/.tracker. Override TRACKER_HOME with an absolute path. `tracker findings 1` prints the topic's directory for ordinary files. Omit the ID for shared files. Context lists filenames without loading file contents. Use `add 1 file PATH 'Explanation'` for an external file. Account items are plain text profile hints. Never enter secrets. Workspaces provide logical filtering within a shared local database. Use separate data roots and OS permissions for stronger isolation.

Run `tracker backup /path/to/new-directory` to snapshot SQLite and copy managed workspace files. Pause file edits during backup. External links and symlinks are excluded. Test a restore by setting TRACKER_HOME to the backup and running `tracker workspace list`.

## Interfaces

- **engine/** contains workspace rules, SQLite storage, migrations, context assembly, proposals and backups. Its SQLite FFI is confined to db.rs.
- **cli/** builds tracker. Use --json for automation. Errors go to stderr with nonzero exit.
- **mcp/** builds tracker-mcp, a stdio server pinned to TRACKER_WORKSPACE at startup. Tools include topics, search, context, track and propose. Review stays in the CLI. Configure the workspace before starting the process.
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

Set the workspace version in Cargo.toml, update Cargo.lock and commit both on main. For the first release the version is already 0.1.0. Push the workflow and version tag together from a clean checkout.

```sh
git tag -a v0.1.0 -m "Tracker 0.1.0"
git push --atomic origin main refs/tags/v0.1.0
```

The Release workflow checks that the tag matches the CLI version and belongs to main. It tests and packages both executables on an Apple Silicon runner, creates a GitHub Release, verifies the downloaded archive against its SHA-256 file and updates Formula/tracker.rb on main using the [Contents API](https://docs.github.com/en/rest/repos/contents#create-or-update-file-contents). The generated formula replaces the initial HEAD formula after the first publish. Edit release/tracker.rb.in for future changes. The workflow token needs contents write access and permission to update main. No additional repository secret is needed.

After a successful run, use `git pull --ff-only` to pick up the formula commit. If the tap update fails after publication, correct the permissions and rerun the workflow. It reuses the existing assets. For local checks run `python3 -B -m unittest release.test_publish` and, on Apple Silicon, `bash release/package.sh`. Local packaging writes to target/dist without publishing.
