// Every command that docs/connect.md and docs/automation.md tell a person to
// use with Hermes or a program, taken from there and run as it stands.
import { existsSync, readFileSync } from 'node:fs'
import { Screen, check, finish, gateway, hermesHome, run, scenario, until } from './lab.mts'

const phone = await gateway(), key = phone.key, agentKey = (await phone.say('agent-key Homelab', 'key')).token
const env = hermesHome('guides'), cwd = `${env.HOME}/cwd`
const lines = (page: string) => [...readFileSync(`${import.meta.dirname}/../../../../docs/${page}.md`, 'utf8').matchAll(/^```sh\n([\s\S]*?)^```/gm)].map(m => m[1])
/** The block that holds [words], with what a person puts in for the parts in <>. */
function block(page: string, words: string, values: Record<string, string> = {}) {
  const found = lines(page).filter(text => text.includes(words)); check(found.length === 1, `${found.length} blocks with ${words} in ${page}.md`)
  return Object.entries(values).reduce((text, [name, value]) => text.replaceAll(`<${name}>`, value), found[0])
}
const shell = async (script: string, ms?: number) => { const r = await run(['bash', '-c', script], { env, cwd, ms }); check(r.code === 0, `${r.code}: ${r.text}`); return r.text }
const connect = (feature: string, body: () => Promise<string | void>) => scenario('docs/connect.md', feature, body)
const automate = (feature: string, body: () => Promise<string | void>) => scenario('docs/automation.md', feature, body)
/** Runs an example against the API server and reads what it answers. */
const curl = async (words: string, values: Record<string, string> = {}, change = (script: string) => script) =>
  JSON.parse((await shell(change(`${block('automation', 'PHONE=', { 'your key': key })}${block('automation', words, values)}`.replaceAll('curl ', 'curl -s ').replaceAll('http://192.168.1.20:9120', phone.direct)))).trim())
const words = (answer: any) => answer.output?.flatMap?.((item: any) => item.content ?? []).map((part: any) => part.text ?? '').join('') ?? ''
phone.file('victim/f', 'x')

await connect('hermes --tui', async () => {
  const s = new Screen(['bash', '-c', block('connect', "hermes --tui", { 'your key': key })], env, cwd)
  await s.wait('─ ready │', 40000); await s.enter('hello'); await s.wait('Mock reply to: hello'); await s.end()
})
await connect('hermes chat -q', async () => check(/Mock reply to: What is on my list/.test(await shell(block('connect', 'hermes chat -q', { 'your key': key }))), 'no answer'))
await connect('hermes peer add, dm', async () => check(/Mock reply to: [\s\S]*Is anything on the calendar/.test(await shell(block('connect', 'hermes peer add', { 'your key': agentKey }))), 'no answer'))
await connect('commands for a computer', async () => {
  // They change a computer that others connect to. Here only their names and options.
  for (const [command, options] of [['webapp password', ['--username']], ['webapp', ['--host', '--no-open']], ['webapp register', ['--lan', '--public-url']], ['gateway restart', ['--detach']], ['auth add', []], ['plugins install', []], ['plugins enable', []]] as const) {
    const help = await shell(`hermes ${command} --help`); for (const option of options) check(help.includes(option), `hermes ${command} has no ${option}`)
  }
  return 'only that the commands and options exist'
})

await automate('chat/completions', async () => { const said = await curl('v1/chat/completions'); check(/Mock reply to: Sum up this order/.test(said.choices?.[0]?.message?.content), JSON.stringify(said)) })
await automate('chat/completions, one conversation, in pieces', async () => {
  const ask = (more: string, header = '') => shell(`curl -s '${phone.api}/v1/chat/completions' -H 'Authorization: Bearer ${key}' -H 'Content-Type: application/json' -H 'X-Hermes-Session-Id: orders' ${header} -d '{"messages":[{"role":"user","content":"${more}"}]${more === 'pieces' ? ',"stream":true' : ''}}'`)
  await ask('first'); const pieces = await ask('pieces'); check(/^data: /m.test(pieces) && /data: \[DONE\]/.test(pieces), pieces.slice(0, 300))
  const kept = await (await fetch(`${phone.base}/api/sessions?limit=50`, { headers: { Authorization: `Bearer ${key}` } })).json() as any
  const chat = kept.sessions.find((s: any) => /pieces/.test(s.preview ?? '')); check(chat && chat.message_count === 4, `the two are not in one chat: ${JSON.stringify(chat)}`)
})
await automate('responses, one conversation', async () => {
  const first = await curl('v1/responses'), second = await curl('v1/responses'); check(/Mock reply to: A new order came in/.test(words(first)), JSON.stringify(first)); check(second.id !== first.id, 'the second is the first')
})
let runId = ''
await automate('runs: once for each key', async () => {
  const one = await curl('Idempotency-Key'), two = await curl('Idempotency-Key'); runId = one.run_id; check(runId && two.run_id === runId, `${JSON.stringify(one)} ${JSON.stringify(two)}`)
})
await automate('runs: status, output, events', async () => {
  const done = await until('the run ends', async () => { const now = await curl('/v1/runs/<run_id>" -H', { run_id: runId }); return now.status === 'completed' && now }); check(/Mock reply to: Order 4711/.test(JSON.stringify(done.output)), JSON.stringify(done))
  const events = await shell(`curl -sN --max-time 5 '${phone.api}/v1/runs/${runId}/events' -H 'Authorization: Bearer ${key}'`); check(/run\.completed/.test(events), events.slice(0, 400))
})
await automate('runs: approval, stop', async () => {
  const start = async (input: string) => (await (await fetch(`${phone.api}/v1/runs`, { method: 'POST', headers: { Authorization: `Bearer ${key}`, 'Content-Type': 'application/json' }, body: JSON.stringify({ input }) })).json() as any).run_id
  const look = async (id: string) => await (await fetch(`${phone.api}/v1/runs/${id}`, { headers: { Authorization: `Bearer ${key}` } })).json() as any
  const id = await start('[[danger]]'), asks = await until('it waits', async () => { const now = await look(id); return now.status === 'waiting_for_approval' && now })
  await curl('/approval"', { run_id: id, request_id: asks.pending_controls[0].request_id }); await until('it goes on', async () => (await look(id)).status === 'completed'); check(existsSync(`${phone.work}/victim`), 'it ran although it was denied')
  const long = await start('[[slowtool]]'); await fetch(`${phone.api}/v1/runs/${long}/stop`, { method: 'POST', headers: { Authorization: `Bearer ${key}` } }); await until('it stops', async () => (await look(long)).status === 'cancelled')
})
await automate('another agent, health', async () => {
  await fetch(`${phone.base}/api/profiles`, { method: 'POST', headers: { Authorization: `Bearer ${key}`, 'Content-Type': 'application/json' }, body: '{"name":"work"}' })
  const said = await curl('v1/chat/completions', {}, script => script.replace('$PHONE/v1', '$PHONE/p/work/v1')); check(said.choices, JSON.stringify(said))
  const { profiles } = await curl('/api/profiles'); check(profiles.some((agent: any) => agent.name === 'work') && profiles[0].name === 'default', JSON.stringify(profiles))
  check((await fetch(`${phone.api}/health`)).ok, '/health wants a key')
})
await automate('a picture', async () => {
  const picture = `data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==`
  const said = await (await fetch(`${phone.api}/v1/chat/completions`, { method: 'POST', headers: { Authorization: `Bearer ${key}`, 'Content-Type': 'application/json' }, body: JSON.stringify({ messages: [{ role: 'user', content: [{ type: 'text', text: 'What is it?' }, { type: 'image_url', image_url: { url: picture } }] }] }) })).json() as any
  check(/image-1\.png|1 pictures/.test(said.choices?.[0]?.message?.content), JSON.stringify(said))
})
await phone.stop(); finish()
