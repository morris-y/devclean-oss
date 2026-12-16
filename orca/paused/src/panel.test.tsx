import { assert, mockHost, mount, test } from 'orca/testing'
import * as panel from './panel'

test('lists paused sessions and resumes the one pressed', async () => {
  let rows = [{ sid: 'bbbb2222-0000', name: 'GTM', detail: '', cmuxGroup: 'GTM群', agent: 'claude', kind: 'pane', where: 'GTM', source: 'nap', cwd: '/p', group: 'Projects', at: 1 }]
  const resumed: string[] = []
  const host = mockHost({
    requests: {
      'paused.list': () => ({ rows }),
      'paused.resume': ({ sid, source }) => {
        resumed.push(sid + ':' + source)
        rows = []
        return { ok: true, message: 'resumed' }
      }
    }
  })
  const view = await mount(panel, { host })
  assert.ok(JSON.stringify(view.tree()).includes('"title":"Projects"'))
  await view.select({ label: '分組' }, 'cmux')
  assert.ok(JSON.stringify(view.tree()).includes('"title":"GTM群"'))
  await view.press({ text: '接回' })
  assert.deepEqual(resumed, ['bbbb2222-0000:nap'])
  assert.ok(view.summary().includes('EmptyState "沒有暫停的 session"'))
  assert.deepEqual(view.errors, [])
  assert.deepEqual(view.refusals, [])
  await view.unmount()
})
