// Another Hermes writes to the agents of the phone: `hermes peer`, as
// docs/connect.md tells it.
import { existsSync } from 'node:fs'
import { check, finish, gateway, hermesHome, run, scenario, until } from './lab.mts'

const phone = await gateway(), isPhone = process.env.TARGET !== 'hermes'
const key = isPhone ? (await phone.say('agent-key Homelab', 'key')).token : 'lab-api-server-key-0123456789'
const env = hermesHome('peer')
const it = (feature: string, body: () => Promise<string | void>) => scenario('hermes peer', feature, body)
const hermes = (args: string[], input?: string, ms?: number) => run(['hermes', 'peer', ...args], { env, cwd: `${env.HOME}/cwd`, input, ms })
const api = async (path: string, token = key) => { const r = await fetch(phone.api + path, { headers: { Authorization: `Bearer ${token}` } }); return { status: r.status, body: await r.json() as any } }
phone.file('victim/f', 'x')
const added = await hermes(['add', 'molty-phone', '--url', phone.api, '--key', key]); check(added.code === 0, added.text)

await it('add, list', async () => {
  const list = await hermes(['list']); check(list.code === 0 && list.text.includes('molty-phone'), list.text)
})
await it('a message and its answer', async () => {
  const { code, text } = await hermes(['dm', 'molty-phone', 'Is anything on the calendar today?']); check(code === 0 && /Mock reply to: [\s\S]*Is anything on the calendar/.test(text), `${code}: ${text}`)
})
await it('a conversation goes on in one chat', async () => {
  const first = JSON.parse((await hermes(['dm', '--json', 'molty-phone', 'And tomorrow?'])).text), second = JSON.parse((await hermes(['dm', '--json', 'molty-phone', 'And then?'])).text)
  check(first.session_id && first.session_id === second.session_id, `${JSON.stringify(first)} ${JSON.stringify(second)}`)
})
await it('a named agent that does not exist', async () => { const { code, text } = await hermes(['dm', 'molty-phone/nobody', 'Hello']); check(code === 1, `${code}: ${text}`); return text.trim().replace(/\s+/g, ' ').slice(0, 160) })
await it('a long task: run, status, stop', async () => {
  const started = JSON.parse((await hermes(['run', '--json', '--idempotency-key', 'ticket-1', 'molty-phone'], '[[slow]] a long one')).text)
  check(started.run_id, JSON.stringify(started))
  const again = JSON.parse((await hermes(['run', '--json', '--idempotency-key', 'ticket-1', 'molty-phone'], '[[slow]] a long one')).text)
  check(again.run_id === started.run_id, 'the same request started twice')
  const now = await hermes(['status', 'molty-phone', started.run_id]); check(/running|queued/.test(now.text), now.text)
  const stopped = await hermes(['stop', 'molty-phone', started.run_id]); check(stopped.code === 0, stopped.text)
  await until('it has stopped', async () => /cancelled/.test((await hermes(['status', 'molty-phone', started.run_id])).text), 20000)
})
if (isPhone) await it('what such a key cannot do', async () => {
  const { text } = await hermes(['dm', 'molty-phone', '[[danger]]'], undefined, 20000)
  check(existsSync(`${phone.work}/victim`), 'another agent deleted a folder')
  const r = await fetch(`${phone.direct}/api/sessions`, { headers: { Authorization: `Bearer ${key}` } }); check(r.status === 401 || r.status === 403, `the list of all chats answered ${r.status}`)
  return text.trim().replace(/\s+/g, ' ').slice(0, 200)
})
await it('a wrong key', async () => {
  await hermes(['add', 'wrong', '--url', phone.api, '--key', 'not-the-key-0123456789']); const { code, text } = await hermes(['dm', 'wrong', 'Hello'])
  check(code === 1 && (await api('/v1/models', 'nonsense')).status === 401, `${code}: ${text}`); return text.trim().replace(/\s+/g, ' ').slice(0, 160)
})
await phone.stop(); finish()
