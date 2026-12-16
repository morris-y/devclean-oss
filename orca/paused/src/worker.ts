// Lists and resumes sessions paused by nap. All judgment stays in nap; this only runs it.
import { execFile } from 'node:child_process'
import { existsSync, readdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs'
import { homedir } from 'node:os'
import { basename, join } from 'node:path'
import type { OrcaWorkerApi } from 'orca/worker'
import type { PausedRow } from './protocol'

/** nap on PATH, else the Claude plugin cache, else the source checkout (Orca's PATH is the GUI one). */
function napBin(): string | null {
  for (const dir of (process.env.PATH ?? '').split(':')) {
    if (dir && existsSync(join(dir, 'nap'))) return join(dir, 'nap')
  }
  const cache = join(homedir(), '.claude/plugins/cache')
  try {
    for (const market of readdirSync(cache)) {
      const base = join(cache, market, 'nap')
      if (!existsSync(base)) continue
      for (const ver of readdirSync(base).sort().reverse()) {
        if (existsSync(join(base, ver, 'bin/nap'))) return join(base, ver, 'bin/nap')
      }
    }
  } catch {
    // no plugin cache
  }
  const src = join(homedir(), 'Projects/nap/bin/nap')
  return existsSync(src) ? src : null
}

function nap(args: string[], timeoutMs: number): Promise<{ code: number; out: string }> {
  const bin = napBin()
  if (!bin) return Promise.resolve({ code: 127, out: 'nap not found' })
  return new Promise((resolve) => {
    execFile(bin, args, { timeout: timeoutMs, maxBuffer: 8 << 20 }, (err, stdout, stderr) => {
      const code = err ? (typeof err.code === 'number' ? err.code : 1) : 0
      resolve({ code, out: (stdout || '') + (code ? stderr || '' : '') })
    })
  })
}

const ORCA = '/Applications/Orca.app/Contents/Resources/bin/orca'

function orcaRepos(): Promise<{ name: string; path: string }[]> {
  return new Promise((resolve) => {
    execFile(ORCA, ['repo', 'list', '--json'], { timeout: 15_000 }, (err, stdout) => {
      try {
        const r = JSON.parse(stdout).result
        const list = (r.repos ?? r) as { displayName?: string; name?: string; path: string }[]
        resolve(err ? [] : list.map((x) => ({ name: x.displayName || x.name || basename(x.path), path: x.path })))
      } catch {
        resolve([])
      }
    })
  })
}

/** The deepest Orca workspace folder holding cwd (what Orca's sidebar would group it under), else the folder name. */
export function groupOf(cwd: string, repos: { name: string; path: string }[]): string {
  const hit = repos
    .filter((r) => cwd === r.path || cwd.startsWith(r.path.replace(/\/$/, '') + '/'))
    .sort((a, b) => b.path.length - a.path.length)[0]
  return hit ? hit.name : cwd === homedir() ? '~ 家目錄' : cwd ? basename(cwd) : '其他'
}

const NAP_PAUSED = join(homedir(), '.local/state/nap/paused.json')
const DEVCLEAN_PAUSED = join(homedir(), '.cache/devclean-paused.json')

type Entry = {
  name?: string
  label?: string
  agent?: string
  kind?: string
  at?: string
  cwd?: string
  ws_id?: string
  loc?: { workspace?: string }
}
type Ledger = Record<string, Entry>

export type CmuxIndex = Record<string, { title: string; group: string }>

/** cmux workspace id -> its name and sidebar group, from cmux's saved session (read even when cmux is closed). */
function cmuxIndex(): CmuxIndex {
  const out: CmuxIndex = {}
  try {
    const s = JSON.parse(
      readFileSync(join(homedir(), 'Library/Application Support/cmux/session-com.cmuxterm.app.json'), 'utf8')
    )
    for (const w of s.windows ?? []) {
      const tm = w.tabManager ?? {}
      const groups = Object.fromEntries(
        (tm.workspaceGroups ?? []).map((g: { id: string; name: string }) => [g.id, g.name])
      )
      for (const ws of tm.workspaces ?? []) {
        const v = { title: ws.customTitle || ws.title || '', group: groups[ws.groupId] || '' }
        for (const id of [ws.workspaceId, ws.stableId]) if (id) out[String(id).toUpperCase()] = v
      }
    }
  } catch {
    // no cmux session saved
  }
  return out
}

function readLedger(path: string): Ledger {
  try {
    return JSON.parse(readFileSync(path, 'utf8')) as Ledger
  } catch {
    return {}
  }
}

/** Atomic rewrite without one entry; nap, devclean and the launcher read these files. */
function dropEntry(path: string, sid: string): boolean {
  const d = readLedger(path)
  if (!(sid in d)) return false
  delete d[sid]
  writeFileSync(path + '.tmp', JSON.stringify(d, null, 1))
  renameSync(path + '.tmp', path)
  return true
}

type NapJson = {
  sessions: { sid?: string; id: string }[]
  paused: Ledger
}

/** nap's and devclean's paused lists in one, minus sessions running again; nap's entry wins a duplicate
 * (it knows the tab). devclean (cmux era) keys a session by id or 8-char job id. */
export function pausedRows(
  data: NapJson,
  devclean: Ledger = {},
  repos: { name: string; path: string }[] = [],
  cmux: CmuxIndex = {}
): PausedRow[] {
  const running = data.sessions.map((s) => s.sid ?? s.id)
  const same = (a: string, b: string) => a.startsWith(b) || b.startsWith(a)
  const isRunning = (sid: string) => running.some((r) => same(r, sid))
  const fromNap = Object.keys(data.paused)
  const row = (sid: string, e: Entry, source: 'nap' | 'devclean'): PausedRow => {
    const own = e.name || sid.slice(0, 8)
    const ws = cmux[(e.ws_id || e.loc?.workspace || '').toUpperCase()]
    const name = ws?.title || own
    return {
      sid,
      source,
      name,
      detail: name === own ? '' : own,
      cmuxGroup: ws?.group || '',
      agent: e.agent || 'claude',
      kind: source === 'nap' ? e.kind || 'pane' : e.kind === 'single' ? 'pane' : 'background',
      where: source === 'nap' ? e.label || '' : 'cmux 時期',
      cwd: e.cwd || '',
      group: groupOf(e.cwd || '', repos),
      at: e.at ? Date.parse(e.at.replace(' ', 'T')) || 0 : 0
    }
  }
  return [
    ...Object.entries(data.paused).map(([sid, e]) => row(sid, e, 'nap')),
    ...Object.entries(devclean)
      .filter(([sid]) => !fromNap.some((n) => same(n, sid)))
      .map(([sid, e]) => row(sid, e, 'devclean'))
  ]
    .filter((r) => !isRunning(r.sid))
    .sort((a, b) => b.at - a.at)
}

/** Reopen a devclean (cmux-era) entry in a new Orca tab of its workspace, as claude-launcher.sh would. */
async function reopenDevclean(sid: string): Promise<{ ok: boolean; message: string }> {
  const e = readLedger(DEVCLEAN_PAUSED)[sid]
  if (!e) return { ok: false, message: 'not in devclean paused list' }
  const repos = await orcaRepos()
  const cwd = e.cwd || homedir()
  const repo = repos
    .filter((r) => cwd === r.path || cwd.startsWith(r.path + '/'))
    .sort((a, b) => b.path.length - a.path.length)[0]
  const q = (x: string) => "'" + x.replace(/'/g, "'\\''") + "'"
  const claude = e.kind === 'single' ? `claude --dangerously-skip-permissions --resume ${sid}` : `claude attach ${sid}`
  const args = [
    'terminal',
    'create',
    '--worktree',
    repo ? `path:${repo.path}` : 'active',
    '--title',
    e.name || sid.slice(0, 8),
    '--command',
    `cd ${q(cwd)} && ${claude}`,
    '--json'
  ]
  return new Promise((resolve) => {
    execFile(ORCA, args, { timeout: 30_000 }, (err, stdout, stderr) => {
      if (err)
        return resolve({
          ok: false,
          message: (stderr || stdout || String(err)).trim().split('\n').pop() || 'orca failed'
        })
      dropEntry(DEVCLEAN_PAUSED, sid)
      resolve({ ok: true, message: 'opened in a new Orca tab' })
    })
  })
}

export default function activate(orca: OrcaWorkerApi): void {
  // The tab in view; nap says what happened, and Orca shows the string.
  orca.commands.register('pause-tab', async () => {
    const r = await nap(['pause', '--front'], 90_000)
    return r.out.trim().split('\n').pop() || '暫停失敗'
  })

  orca.panels.handle('paused.list', async () => {
    const r = await nap(['sessions', '--json'], 60_000)
    if (r.code !== 0) return { rows: [], error: r.out.trim().split('\n').pop() || 'nap failed' }
    try {
      return {
        rows: pausedRows(JSON.parse(r.out) as NapJson, readLedger(DEVCLEAN_PAUSED), await orcaRepos(), cmuxIndex())
      }
    } catch {
      return { rows: [], error: 'nap gave no JSON' }
    }
  })

  orca.panels.handle('paused.resume', async ({ sid, source }) => {
    if (source === 'devclean') return reopenDevclean(sid)
    // nap waits for the session to come up (and for Codex's lock), so allow it time.
    const r = await nap(['resume', sid], 150_000)
    return { ok: r.code === 0, message: r.out.trim().split('\n').pop() || '' }
  })

  orca.panels.handle('paused.forget', async ({ sid, source }) => ({
    ok: dropEntry(source === 'nap' ? NAP_PAUSED : DEVCLEAN_PAUSED, sid)
  }))
}
