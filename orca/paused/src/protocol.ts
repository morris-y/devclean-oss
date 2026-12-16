// The panel <-> worker contract, declared once: src/panel.tsx and src/worker.ts both read it.
export {}

export type PausedRow = {
  sid: string
  name: string // its cmux workspace's name when it had one, else the session's own name
  detail: string // the session's own name when the title is the workspace's, else ''
  agent: string
  kind: string // pane | background
  where: string // the tab or pane it waits in, '' when gone
  source: 'nap' | 'devclean' // whose paused list holds it: that tool brings it back
  cwd: string
  group: string // the Orca workspace its folder belongs to, as Orca's sidebar groups it
  cmuxGroup: string // the cmux sidebar group its workspace sat in, '' when none
  at: number // epoch ms it was paused
}

declare module 'orca' {
  interface PluginRequests {
    /** Sessions nap has paused and that are not running again, newest first. */
    'paused.list': { output: { rows: PausedRow[]; error?: string } }
    /** `nap resume <sid>`: back in its own tab when that tab is still open. */
    'paused.resume': { input: { sid: string; source: 'nap' | 'devclean' }; output: { ok: boolean; message: string } }
    /** Drop it from the paused list: the transcript stays, so `claude --resume <id>` still finds it. */
    'paused.forget': { input: { sid: string; source: 'nap' | 'devclean' }; output: { ok: boolean } }
  }
}
