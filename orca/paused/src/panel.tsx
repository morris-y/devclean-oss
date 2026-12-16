// Paused sessions: Orca drops a tab from its agents list when its agent exits, so nap's pauses show here.
import {
  atom,
  Button,
  Callout,
  Collapsible,
  EmptyState,
  Heading,
  List,
  RadioGroup,
  ListItem,
  plugin,
  read,
  RelativeTime,
  Row,
  set,
  Stack,
  Text,
  update,
  type PanelContext
} from 'orca'
import type { PausedRow } from './protocol'

const rows = atom<PausedRow[] | null>(null)
const error = atom<string>('')
const busy = atom<Record<string, boolean>>({})
const note = atom<string>('')
const mode = atom<'folder' | 'cmux'>('groupBy', 'folder', { persist: 'plugin' })
const NO_CMUX = '沒有 cmux group'

async function refresh(): Promise<void> {
  const answer = await plugin.request('paused.list')
  set(rows, answer.rows)
  set(error, answer.error ?? '')
}

async function resume(row: PausedRow): Promise<void> {
  update(busy, (b) => ({ ...b, [row.sid]: true }))
  set(note, '')
  const answer = await plugin.request('paused.resume', { sid: row.sid, source: row.source })
  update(busy, (b) => ({ ...b, [row.sid]: false }))
  set(note, answer.ok ? `已接回 ${row.name}` : `接回失敗：${answer.message}`)
  await refresh()
}

async function forget(row: PausedRow): Promise<void> {
  const answer = await plugin.request('paused.forget', { sid: row.sid, source: row.source })
  set(note, answer.ok ? `已移除 ${row.name}（對話檔還在：claude --resume ${row.sid.slice(0, 8)}）` : `移除失敗：${row.name}`)
  await refresh()
}

/** Rows by Orca workspace, the group with the latest pause first (rows arrive newest first). */
export function byGroup(list: PausedRow[], by: 'folder' | 'cmux' = 'folder'): [string, PausedRow[]][] {
  const groups = new Map<string, PausedRow[]>()
  for (const row of list) {
    const key = by === 'cmux' ? row.cmuxGroup || NO_CMUX : row.group
    groups.set(key, [...(groups.get(key) ?? []), row])
  }
  // the leftover bucket goes last
  return [...groups.entries()].sort(([a], [b]) => Number(a === NO_CMUX) - Number(b === NO_CMUX))
}

function rowView(row: PausedRow, busy: boolean) {
  const where = row.detail || (row.kind === 'background' ? '背景' : row.where || '分頁已關')
  return (
    <ListItem
      key={row.sid}
      icon="pause"
      title={row.name}
      description={`${row.agent === 'claude' ? '' : row.agent + ' · '}${where} · ${row.sid.slice(0, 8)}`}
    >
      <Row justify="between">
        <Text muted size="xs">
          暫停於 <RelativeTime at={row.at} />
        </Text>
        <Row gap="xs">
          <Button size="sm" variant="ghost" disabled={busy} onPress={() => forget(row)}>
            不需要
          </Button>
          <Button size="sm" disabled={busy} onPress={() => resume(row)}>
            {busy ? '接回中…' : '接回'}
          </Button>
        </Row>
      </Row>
    </ListItem>
  )
}

export function setup(_ctx: PanelContext): void {
  void refresh()
}

export default function Panel() {
  const list = read(rows)
  const err = read(error)
  const working = read(busy)
  const msg = read(note)
  const by = read(mode)
  return (
    <Stack gap="md">
      <Row justify="between">
        <Heading>已暫停</Heading>
        <Button variant="ghost" size="sm" icon="refresh" onPress={refresh}>
          重新整理
        </Button>
      </Row>
      <RadioGroup
        label="分組"
        orientation="horizontal"
        value={by}
        options={[
          { value: 'folder', label: '依資料夾' },
          { value: 'cmux', label: '依 cmux group' }
        ]}
        onChange={(v) => set(mode, v === 'cmux' ? 'cmux' : 'folder')}
      />
      {err ? <Callout tone="danger" title="讀不到 nap">{err}</Callout> : null}
      {msg ? <Text muted size="xs">{msg}</Text> : null}
      {list === null ? (
        <Text muted>讀取中…</Text>
      ) : list.length === 0 ? (
        <EmptyState title="沒有暫停的 session" description="用 nap pause 或 devclean 暫停的 session 會列在這裡。" icon="pause" />
      ) : (
        <Stack gap="sm">
          {byGroup(list, by).map(([group, items]) => (
            <Collapsible key={group} title={group} description={`${items.length} 個`} defaultOpen={items.length <= 5}>
              <List>{items.map((row) => rowView(row, !!working[row.sid]))}</List>
            </Collapsible>
          ))}
          {/* room under the last row: Orca's floating button sits over the panel's bottom-right corner */}
          <Text size="xs"> </Text>
          <Text size="xs"> </Text>
        </Stack>
      )}
    </Stack>
  )
}
