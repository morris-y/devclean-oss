# devclean

[繁體中文](README.zh-TW.md)

A disk and memory keeper for a Mac that runs many [Claude Code](https://claude.com/claude-code) sessions in [cmux](https://cmux.dev) (Orca also works). It uses only the Python 3 standard library that ships with macOS.

It does four things:

1. **Cleans disk** every night at 03:00: idle git worktrees, Rust `target/` dirs, stale caches, long-running dev servers.
2. **Watches memory** every 15 minutes: notifies when swap passes 8G or memory pressure rises, and names the Claude sessions using the most memory.
3. **Menu bar app (DevcleanBar)**: shows swap in the menu bar; the panel has Memory, Dev server and Disk tabs. Jump to a session, pause it, pause or resume many at once.
4. **cmux sidebar**: a custom sidebar (`cmux/sidebars/devclean.js`) adds a right-click "pause in devclean" for one or more workspaces. Selecting a paused workspace later resumes its session.

## Safety rules

- **Research and scratch data is never deleted automatically.** Big untracked files in repos, `~/.claude/jobs/*/tmp`, large non-cache dirs in `~/.cache`: these are only listed in `~/.claude/devclean-reminder.txt` and a notification. You decide.
- **A worktree is removed only when nothing can be lost.** It is kept if it has uncommitted changes, unpushed commits, untracked files that are not build output, or was touched in the last day. The branch itself is never deleted.
- **Dev servers**: local dev servers stop after 2 h; folders listed in `company_dirs` get 24 h. PM2 apps are stopped with `pm2 stop`, never killed.
- **Default is a dry run.** `devclean` prints what it would do; only `--apply` (the nightly job) acts.

## Install

```bash
git clone https://github.com/morris-y/devclean-oss.git ~/Projects/devclean
~/Projects/devclean/install.sh --dry-run   # see what it would do
~/Projects/devclean/install.sh
```

`install.sh` detects cmux, Orca, Claude Code, nvm, pm2, SwiftBar and your projects folder (`~/Projects`, `~/projects`, `~/code`, `~/dev` or `~/src`), then:

1. Symlinks `bin/devclean` and `bin/agents-restore` into `~/.local/bin`. With cmux, links the custom sidebar into `~/.config/cmux/sidebars/` and selects it. With SwiftBar, links the plugin.
2. Builds `~/Applications/DevcleanBar.app` from `app/DevcleanBar.swift` (needs `swiftc` from the Xcode Command Line Tools).
3. Writes `~/.config/devclean/config.json` if there is none. An existing one is never overwritten.
4. Installs and loads three launchd jobs: the 03:00 cleanup, the 15-minute memory check, and DevcleanBar at login.
5. Merges a SessionStart hook into `~/.claude/settings.json`, keeping every other setting; skipped if a devclean hook is already there. The hook starts the resume watcher inside cmux, refreshes the cmux tab snapshot, and tells Claude when scratch data is waiting for your decision.

Re-running it is safe. Because files are symlinked, edits in the repo take effect at once, except `DevcleanBar.swift`, which needs `install.sh` again.

The first time you click "jump" in the panel, macOS asks whether DevcleanBar may control cmux. Allow it.

## Pause and resume

1. When you pause a session from the panel or the sidebar, devclean records which cmux pane it was in (`~/.cache/devclean-paused.json`) and ends its `claude` process. The transcript stays on disk.
2. When you later switch to that workspace, the watcher receives cmux's `workspace.selected` event and types `claude --resume <session id>` into the pane, only if the pane sits at a shell prompt.
3. Each pause is resumed at most once.

It only fires when you switch *into* the workspace. Pausing exists to free memory now and resume when you come back.

## Commands

| Command | What it does |
|---|---|
| `devclean` | Dry run: list what would be cleaned |
| `devclean --apply` | Clean (the 03:00 job runs this) |
| `devclean --mem` | Memory report, written to `~/.claude/devclean-memory.txt` |
| `devclean --plan-json` | Dry run of the nightly cleanup as JSON for the panel |
| `devclean --batch` | Dialog to pause or resume many sessions |
| `devclean --stop <job>` | Pause one session |
| `devclean --jump <workspace id>` | Switch to a cmux workspace |
| `devclean --restart-dev <pid>` | Clear a dev server's cache and restart it (asks first) |
| `devclean --kill-orphan <pid>` | End an orphaned test-runner process (re-checks first) |
| `devclean --watch` | The resume watcher (started by the SessionStart hook) |
| `devclean --selftest` | Run every self-check |

## Configuration

Optional. `~/.config/devclean/config.json`, or the path in `DEVCLEAN_CONFIG`. Every key can be left out; see [config.example.json](config.example.json).

| Key | Default | Purpose |
|---|---|---|
| `projects_root` | `~/Projects` | Root scanned for worktrees and dev servers (`DEVCLEAN_ROOT` wins) |
| `company_dirs` | `[]` | Dev servers under these folders get 24 h instead of 2 h (`DEVCLEAN_COMPANY`, `:`-separated) |
| `test_apps` | off | Quit stale builds of a desktop app you test from worktrees: `bundle_prefix`, `exempt`, `repo`, `dev_binary`, `helpers`, `mutation_dir_prefix`, `keep_target_globs` |
| `extra_orphan_helpers` | `[]` | Extra command-line fragments to treat as helpers that are stopped once their parent is gone |
| `backup_dir`, `backup_per_file_dirs` | off | Remind about backups older than 30 days |
| `pane_wrapper` | off | Resume single-session panes with your own launcher: `panes_file`, `command` |
| `nap_bin` | auto | Path to nap, used only to pause sessions in Orca tabs. cmux panes do not need it |

`claude` is found with `command -v claude`, then `~/.local/bin/claude` (override with `CLAUDE_BIN`); `cmux` from `PATH`, then the one inside cmux.app.

## Limits

- cmux's socket only accepts processes started inside cmux, so launchd and the menu bar app cannot reach it. The SessionStart hook saves a tab snapshot (`~/.cache/devclean-cmux.json`) that the panel reads; it can be a few minutes old.
- Claude's pre-warmed spare processes (~300M each, no session yet) are listed under other memory users, not as sessions.

## Uninstall

```bash
for f in ~/Library/LaunchAgents/com.morris.devclean*.plist; do launchctl bootout gui/$UID "$f"; rm "$f"; done
rm -rf ~/Applications/DevcleanBar.app ~/.local/bin/devclean ~/.local/bin/agents-restore ~/.config/cmux/sidebars/devclean.js
```

Then remove the entry containing `devclean` from `hooks.SessionStart` in `~/.claude/settings.json`.

## Files

| File | Contents |
|---|---|
| `~/.config/devclean/config.json` | Your settings |
| `~/.claude/devclean-reminder.txt` | Scratch data waiting for your decision |
| `~/.claude/devclean-memory.txt` / `.json` | Latest memory report |
| `~/Library/Logs/devclean*.log` | Cleanup, memory, watcher logs |

## License

MIT
