# nap: pause and resume Claude Code sessions (product design)

Status: built as v0.1.0 in its own repo (`nap`, 2026-11-29). The current
design, with as-built notes, lives there in `docs/design.md`; this copy is the original proposal. devclean keeps its
own pause/resume (L3 via `claude-launcher.sh` and `--watch`); switching its panel to call nap is not
done yet.

## Why

Many Claude sessions on a 16 GB Mac push swap to 12+ GB. Pausing idle sessions freed about 5 GB on
2026-11-29, but the same run paused a working orchestrator (see Incident below). The tool has to make
"which sessions can stop" safe and "bring it back where it was" one action, for any user's setup.

## First principles

- A session's real state is on disk: transcript, cwd, launch flags. The process and its memory are a cache.
- **Pause** = record how to bring it back exactly (the *resume recipe*), then end the process.
- **Resume** = run the recipe in the place the user saw it.
- It can only go wrong three ways: stopping a session that is working, an incomplete recipe (missing env or
  wrapper), or resuming in the wrong place. The product is about getting these three right.

## Native vs ours

Claude Code already provides (use it, never reimplement):

- `claude --resume <id>`, `claude --bg --resume <id>`, `claude stop|attach|logs|respawn|rm` for background sessions.
- `--fork-session` (what "background this session" uses).
- `claude agents --json`: active interactive and background sessions with state `busy|idle|blocked`.
- Transcripts on disk, so stopping loses nothing.

nap adds only what Claude lacks:

1. Safety rules: may this session stop?
2. Resume recipes for foreground (pane) sessions: copy the live process's argv and allowlisted env, swap the
   session id. No hardcoded per-feature rules (today devclean special-cases Code Mode and custom pane wrappers).
3. Reopening in the original terminal pane (terminal adapters).
4. Memory accounting: claude plus its MCP servers and other children.

Public CLI first; undocumented files (`~/.claude/sessions/*.json`, `~/.claude/jobs/*/state.json`) only as a
fallback, with `nap doctor` detecting format drift. Other users run other Claude versions.

## Safety rules

A session may be paused only if all pass. Each rule is a small pure function, tested with fixture
`claude agents --json` output and a fixture process list.

| Rule | Source |
|---|---|
| Native state is not `busy` or `blocked` | `claude agents --json` |
| No working children (tests, builds, subagents); MCP servers excluded | process tree |
| No live background job forked from it | `--session-id <job> --fork-session --resume .../<sid>.jsonl` in ps (devclean `forked_to_bg`, a6713ba) |
| Idle for N hours | supporting signal only, never decisive alone |

Default is suggest-only: list candidates, the user picks. Auto-pause is opt-in and only under memory pressure.
Pinning ("never stop this") was dropped: unused in the self-hosted version, and the rules plus list-first cover
it. Add it back if auto-pause users hit a case the rules miss.

## Modules

```
nap/
  core/      inventory (what runs, where, how much memory) + safety rules + pause/resume engine (recipes in one JSON file)
  adapters/  one file per terminal: cmux, tmux, plain (no panes: print the resume command)
  cli/       nap sessions [--json] | pause <name|id>... [--yes] | resume <name|id>... | doctor
  plugin/    Claude Code plugin: a skill + /nap command (list, wait for the user's pick, then pause)
```

A terminal adapter answers three questions: which pane is this process in, what is the pane called, how to
run a command in that pane. Start with cmux and plain; tmux next; others on demand.

Implementation: single-file Python, stdlib only. Trade-off: a fresh Mac may lack Python 3 (`nap doctor`
checks); a Go single binary avoids that at higher build cost.

Open question: whether a Claude Code plugin can put a CLI on the user's PATH. Check the plugin docs before
starting; otherwise the skill installs it on first use.

## What the installing agent must detect

Most of this is detected; only the preferences at the end are asked.

1. **OS and machine**: macOS or Linux (`ps -E` vs `/proc/<pid>/environ`), RAM and swap (`sysctl hw.memsize`,
   `vm.swapusage` / `free`), notifications (`osascript` / `notify-send`), a scheduler (launchd / systemd user).
2. **Claude Code**: version and whether `claude agents --json` exists; how claude processes look (a self-restarted
   client shows as `versions/<v>`: devclean once killed these by mistake); `CLAUDE_CONFIG_DIR`; background daemon on.
3. **How the user launches Claude** (the easiest to miss): per live process, its argv and parent. Wrappers
   (`caffeinate`, aliases, launch scripts, custom wrappers) must be reused on resume. Flags (`--dangerously-skip-permissions`,
   `--model`, `--settings`, cmux's `--mcp-config`). Env that changes behaviour (`CLAUDE_CODE_EXPERIMENTAL_CODE_MODE`).
   **Env is copied by allowlisted name only (`CLAUDE_CODE_*`); never write key values into the recipe file.**
4. **Terminal**: which one (`CMUX_*`, `TMUX`, `ITERM_SESSION_ID`, `TERM_PROGRAM` in the process env); pid to pane and
   pane name; can it send a command to a pane (`cmux send`, `tmux send-keys`); **does the pane survive claude exiting**
   (parent is a shell: yes; parent is the terminal: the tab closes); are panes started lazily (cmux starts a tab's
   terminal only when first selected, hence a watcher or launch-script hook).
5. **What runs around each session**: children (tests, builds, dev servers vs MCP servers), live background forks,
   project roots (devclean assumes `~/Projects`).
6. **Permissions**: macOS Automation prompts for AppleScript control; terminal socket passwords (cmux).
7. **Preferences (ask)**: idle threshold; suggest-only or auto-pause under memory pressure; manage background
   sessions too or not.

### Capability levels

Report the level reached and what is missing, instead of requiring the full setup.

| Level | Can do | Needs |
|---|---|---|
| L0 | list sessions, memory each, which may stop | claude |
| L1 | pause and print the resume command | `claude agents --json` |
| L2 | resume in the original pane with one command | terminal can send to a pane, pane survives exit |
| L3 | resume automatically when the user returns to the tab (devclean today) | L2 + launch-script hook or watcher + scheduler |
| L4 | warn under memory pressure | L3 + notifications |

Install check: start a throwaway session, pause, resume, confirm the same session id in the same pane. Only then
report the level. Detection alone is not evidence.

### devclean specifics that do not ship

cmux single-session shim and `claude-launcher.sh`, custom pane wrapper files, `~/Projects`, launchd
jobs, hardcoded Chinese notification text. In nap each becomes "use it if detected, else drop a level".

## Plan

1. Extract the core into a new repo: `sessions`, `pause`, `resume`, `doctor`; cmux and plain adapters; idle from
   native state. devclean calls it. Dogfood locally until it never stops a working session.
2. Claude Code plugin: skill + `/nap`; install once on a clean environment (no personal config).
3. Open up: tmux adapter, README, plugin marketplace.

## Incident 2026-11-29 (why the fork rule exists)

A bulk pause judged idleness by the last message in each session's own transcript. One orchestrator pane's session
(`edb14e1d`) had been backgrounded into job `6ca963f7`; the pane's claude kept registering as `edb14e1d` while only
showing the job, and `edb14e1d`'s transcript stopped updating, so it looked 65 h idle and was paused. Resuming it by
that id woke the pre-fork conversation; the fix was `claude attach 6ca963f7`. The job itself never stopped.
Lessons: use native state and lineage, not transcript age; resume a pane that showed a background job with
`attach`; show the list before pausing.
