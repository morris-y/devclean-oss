import { assert, test } from 'orca/testing'
import { groupOf, pausedRows } from './worker'

test('drops paused entries that run again and sorts newest first', () => {
  const rows = pausedRows({
    sessions: [{ id: 'aaaa1111', sid: 'aaaa1111-0000' }],
    paused: {
      'aaaa1111-0000': { name: 'resumed by hand', at: '2026-12-02 07:00:00' },
      'bbbb2222-0000': { name: 'old', label: 'GTM', at: '2026-12-01 07:00:00' },
      'cccc3333-0000': { kind: 'background', at: '2026-12-02 09:00:00' }
    }
  })
  assert.deepEqual(rows.map((r) => r.sid), ['cccc3333-0000', 'bbbb2222-0000'])
  assert.equal(rows[0].name, 'cccc3333')
  assert.equal(rows[1].where, 'GTM')
})

test('groups a folder under the deepest Orca workspace holding it', () => {
  const repos = [
    { name: 'Projects', path: '/u/Projects' },
    { name: 'acme', path: '/u/Projects/acme' }
  ]
  assert.equal(groupOf('/u/Projects/acme/acme-be/server', repos), 'acme')
  assert.equal(groupOf('/u/Projects/web-app', repos), 'Projects')
  assert.equal(groupOf('/u/Projects/acmex', repos), 'Projects')
  assert.equal(groupOf('/elsewhere/research', repos), 'research')
})

test('merges devclean entries, nap wins a duplicate, running ones drop', () => {
  const rows = pausedRows(
    { sessions: [{ id: 'dddd4444' }], paused: { 'aaaa1111-0000': { name: 'nap one', at: '2026-12-02 07:00:00' } } },
    {
      aaaa1111: { name: 'dup in devclean', at: '2026-12-01 07:00:00' },
      dddd4444: { name: 'running again', at: '2026-12-01 07:00:00' },
      eeee5555: { name: 'old', kind: 'single', at: '2026-11-04 07:00:00', cwd: '/u/Projects/acme' }
    },
    [{ name: 'acme', path: '/u/Projects/acme' }]
  )
  assert.deepEqual(rows.map((r) => `${r.sid}:${r.source}`), ['aaaa1111-0000:nap', 'eeee5555:devclean'])
  assert.equal(rows[1].group, 'acme')
  assert.equal(rows[1].kind, 'pane')
})

test('titles a row with its cmux workspace name and files it under that cmux group', () => {
  const rows = pausedRows(
    { sessions: [], paused: { 'aaaa1111-0000': { name: 'nap one', loc: { workspace: 'ws-b' } } } },
    { da9ceda3: { name: 'da9ceda3', ws_id: 'ws-a' }, ffff6666: { name: 'loose' } },
    [],
    { 'WS-A': { title: 'helper-tools', group: 'Tools' }, 'WS-B': { title: 'paper', group: 'Research' } }
  )
  const by = Object.fromEntries(rows.map((r) => [r.sid, r]))
  assert.equal(by.da9ceda3.name, 'helper-tools')
  assert.equal(by.da9ceda3.detail, 'da9ceda3')
  assert.equal(by.da9ceda3.cmuxGroup, 'Tools')
  assert.equal(by['aaaa1111-0000'].cmuxGroup, 'Research')
  assert.equal(by.ffff6666.name, 'loose')
  assert.equal(by.ffff6666.cmuxGroup, '')
})
