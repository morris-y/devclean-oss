# cmux extensibility: product observations for a modular terminal

Written 2026-11-13 after building devclean's cmux custom sidebar (`cmux/sidebars/devclean.js`):
multi-select workspaces → right-click → "pause in devclean", plus agent status, search and a
"waiting on you" list. Audience: anyone designing a plugin / customization system for a
terminal or agent workspace app.

Sources: hands-on build, cmux docs
([custom-sidebars.md](https://raw.githubusercontent.com/manaflow-ai/cmux/main/docs/custom-sidebars.md)),
`cmux --help`, a scan of community repos and cmux issues (links below). Where something is
inferred rather than observed, it says so.

## 1. The customization ladder

cmux exposes customization as layers, each more powerful and more costly than the last:

| Layer | What it changes | Mechanism | Reload |
|---|---|---|---|
| Settings | typed preferences (appearance, sidebar tint, notifications, shortcuts) | `~/.config/cmux/cmux.json` (JSONC), schema-validated keys | file watcher, no restart |
| Customization | tab-bar buttons, "+" button click and its context menu, custom actions/commands, right sidebar | structural sections in the same `cmux.json` | file watcher |
| Workspace groups | collapsible sidebar sections anchored on a workspace | CLI / socket API (`cmux workspace group …`) + config | live |
| Status from inside terminals | sidebar status pills, progress bars, notifications, logs | CLI from any process in a pane: `cmux set-status`, `set-progress`, `notify`, `log` | live |
| Agent hooks | agent state (working / needs input / idle), subagents | `cmux hooks claude\|codex\|omp …` fed by the agent's own hook system | live |
| Custom sidebars | the whole left (or right) panel | sandboxed JS in `~/.config/cmux/sidebars/*.js`, native-rendered | on save |
| Full automation | everything | CLI + Unix-socket JSON-RPC (`cmux rpc`, `cmux capabilities --json`) | n/a |

Observation: most users only ever touch the first two layers; the lower layers exist so that
power users never need a fork. Every layer is file- or CLI-based, so agents can configure it too.

## 2. How custom sidebars work (technical model)

- **Declarative, native-rendered DSL.** A sidebar is a JS file whose API mirrors SwiftUI:
  `VStack/HStack/ZStack`, `Text`, `Image` (SF Symbols), `Button`, `Menu`, `TextField`,
  `ForEach`, `Reorderable`, `ProgressView`, shapes; chainable modifiers (`.font`, `.padding`,
  `.background`, `.hoverBackground`, `.layoutPriority`, `.marquee`, `.contextMenu`, `.onTap`).
  The host renders real native views, so a plugin looks and scrolls like built-in UI.
- **Run once + fine-grained reactivity.** `sidebar(fn)` runs once and returns a view tree.
  Any prop given as a function becomes a live binding. State is `signal()` / `computed()`;
  writing a signal re-runs only the bindings that read it. Lists reconcile by key.
- **Read-only data context, refreshed ~1 s.** `data.workspaces()` gives id, title, directory,
  branch, dirty, ports, unread, status lane, PRs, progress, latest agent message, and
  `agents[]` (kind, status, since-epoch, subagent children). Groups and global counts too.
- **Capability-limited actions.** A plugin can only: call an allow-listed RPC
  (`cmux("workspace.select", …)`, group/rename/close/move), `openURL(url)`, `log()`,
  and `clipboard.write()` (only synchronously inside a user click). No filesystem, no process
  spawning, no network.
- **Safety rails.** A watchdog kills runaway evaluation; errors render inside the sidebar with a
  line number; `cmux sidebar validate <name>` checks a file from the CLI.
- **Distribution UX.** A template gallery (6 built-ins) with Try (temporary) → Keep / Revert,
  `cmux sidebar try <template>` writes an editable copy, `cmux sidebar select <name>` activates.
  Sidebars are plain files, so sharing is "copy this file" or a git repo.

## 3. What we hit while building one (lessons)

1. **No contribution points → full replacement.** We wanted one extra item in the built-in
   workspace right-click menu. The built-in menu cannot be extended, so we had to replace the
   entire sidebar with a 600-line template copy just to add one menu item. *Lesson:* offer small
   contribution points (menu items, row badges, row subtitle, toolbar buttons) before offering
   whole-panel replacement. Most plugins only need one of these.
2. **Sandbox needs an escape hatch; the URL scheme became one.** The sidebar cannot run
   commands, so: sidebar `openURL("devclean://stop-ws?ws=<ids>")` → our menu-bar app registers
   `devclean://` → it runs the CLI. Works, but it is an ad-hoc bridge with no permission prompt,
   no return value and no error channel back to the plugin. *Lesson:* design an explicit,
   permissioned "call my companion command" capability with a result callback.
3. **Identity propagation via environment variables is what made the mapping possible.**
   Every process in a cmux pane gets `CMUX_WORKSPACE_ID` / `CMUX_SURFACE_ID`, so any tool can
   map a process (here: a Claude session) to the workspace the user clicked. *Lesson:* stamp
   workspace/pane identity into child process env from day one; external tools depend on it.
   Caveat we hit: macOS hides the environment of Apple platform binaries from `ps -E`, so this
   only works for non-system executables (node, brew python). Inferred from tests, not documented.
4. **One data schema everywhere.** The CLI JSON and the plugin data context name the same
   things differently (`current_directory` vs `directory`, `listening_ports` vs `ports`), and
   the CLI lacks `agents`. Debugging a plugin from the CLI was therefore impossible; we had to
   smuggle data out through `openURL` to see what the runtime saw. *Lesson:* one schema for
   CLI, RPC and plugins, plus a "dump the data context" debug command.
5. **Docs vs runtime drift.** `data.clock()` is documented but returned nothing in practice.
   *Lesson:* generate API docs from the runtime, and ship a contract test per data key.
6. **DSL footguns.** (a) `computed()` evaluates eagerly, so declaration order matters (a TDZ
   error). (b) Layout priority: bare truncating `Text` defaults to priority 1, but wrapping it in
   a `VStack` drops it to 0 — same as the neighboring `Spacer` — so the row splits in half and
   titles truncate mid-row. (c) No conditional-view helper; you hide things by returning `""`
   or a `null` background. *Lesson:* these are SwiftUI semantics leaking into a JS API; either
   document them prominently or smooth them (e.g. `If(cond, view)`).
7. **Hot reload + validate made iteration fast.** Edit → save → `cmux sidebar reload` → see it.
   Errors with line numbers in the panel itself. This is the part most worth copying.

## 4. Community signal (thin: ~20 GitHub repos, mostly 0–8 stars, Oct–Nov 2026)

What people build, in order of frequency:

1. **Agent-state boards**: color/sort workspaces by agent state, "needs you" on top
   ([cmux-sentinel](https://github.com/oliver-kriska/cmux-sentinel),
   [cmux-agent-inbox](https://github.com/cpenner461/cmux-agent-inbox),
   [cmux-custom-dashboard](https://github.com/AgentLayer1/cmux-custom-dashboard)).
2. **Usage meters** for Claude/Codex plan limits, fed by external pollers (plugins cannot fetch).
3. **Trees and grouping**: nested groups from `Work/Backend/API` names, session trees like the
   Claude/Codex desktop apps ([cmux-sidebar](https://github.com/s4ff0x/cmux-sidebar),
   [cmux-sessions-sidebar](https://github.com/dylanjcastillo/cmux-sessions-sidebar)).
4. Long tail: PR/CI panels ([cmux-cockpit](https://github.com/jonyardley/cmux-cockpit)),
   themes, calendars. Official examples: [Examples/CustomSidebars](https://github.com/manaflow-ai/cmux/tree/main/Examples/CustomSidebars).

Requested-but-missing (cmux issues): PR checks / subagents / todos as data
([#14802](https://github.com/manaflow-ai/cmux/issues/14802)); telling background work from idle
([#19056](https://github.com/manaflow-ai/cmux/issues/19056),
[#34434](https://github.com/manaflow-ai/cmux/issues/34434)); per-surface program status
([#42084](https://github.com/manaflow-ai/cmux/issues/42084)); horizontal scroll, sticky
headers, custom fonts ([#41755](https://github.com/manaflow-ai/cmux/issues/41755),
[#33398](https://github.com/manaflow-ai/cmux/issues/33398),
[#21114](https://github.com/manaflow-ai/cmux/issues/21114)).

Takeaway: for an agent-centric terminal, **agent state is the killer data**. Nearly every
community plugin is a different view over "which agent needs me, which is working, for how long".

## 5. Suggestions for a modular terminal

1. Ship the ladder: settings file → structural config → status CLI → contribution points →
   full-panel plugins → RPC. Each layer hot-reloads.
2. Contribution points first (menu items, row decorations, toolbar buttons, status pills);
   full replacement only as the last rung. This avoids the "fork a 600-line template" trap.
3. Declarative plugin UI rendered by the host (consistent look, safe), with reactive bindings.
4. Capability model: plugins declare what they need (RPC methods, open URL, run companion
   command, network) and the user grants it once. Give the "run a command" capability a
   result channel instead of forcing URL-scheme hacks.
5. One schema for CLI, RPC and plugin data; a `dump-context` command; contract tests per key.
6. Agent state as first-class data (status, since, waiting-for-input, subagents, last message),
   fed by agent hooks; this is what users build on top of.
7. Stamp workspace/pane identity into child process env.
8. Gallery with Try / Keep / Revert, `validate` CLI, in-panel errors with line numbers.
