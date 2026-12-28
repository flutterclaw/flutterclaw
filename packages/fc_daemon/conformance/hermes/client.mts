// The shared TypeScript client of Hermes against the phone.
import { existsSync, readFileSync } from 'node:fs'
import { Client, signIn } from './gateway.mts'
import { check, finish, gateway, scenario, sleep, until } from './lab.mts'

const phone = await gateway()
const it = (feature: string, body: () => Promise<string | void>) => scenario('TypeScript client', feature, body)
const files = () => { phone.file('victim/f', 'x'); phone.file('victim2/f', 'x'); phone.file('readme.txt', 'Read me.\n') }
let c = await new Client(phone.base, { token: phone.key }).open()
files()

await it('sign in with the page and the number', async () => {
  const denied = await signIn(phone, (choices, shown) => choices.find(x => x !== shown)!)
  check('refused' in denied, 'a wrong number was accepted')
  const login = await signIn(phone) as any
  const other = await new Client(phone.base, { bearer: login.access_token }).open()
  await other.request('session.list', {})
  const closed = new Promise<number>(done => (other as any).socket?.addEventListener('close', (e: any) => done(e.code)))
  const out = await fetch(`${phone.base}/auth/native/logout`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ login_id: login.login, token: login.refresh_token, access_token: login.access_token }) })
  check((await out.json() as any).revoked, 'not signed out')
  check(await Promise.race([closed, sleep(3000)]) === 4401, 'the socket stayed open after signing out')
})
await it('sign in with an access key', async () => {
  const r = await fetch(`${phone.base}/api/profiles`, { headers: { 'X-Hermes-Session-Token': 'fcgw_wrong' } })
  check(r.status === 401, `a wrong key got ${r.status}`)
  await c.http('GET', '/api/profiles')
})
let chat = ''
await it('new chat, streaming, list', async () => {
  chat = await c.create({ title: 'First chat' })
  const from = c.seen.length, done = await c.turn(chat, '[[markdown]] please')
  check(done.text.includes('| 1 | 2 |'), `the answer: ${done.text}`)
  check(c.streamed(chat, from).trim() === done.text.trim(), 'the pieces are not the answer')
  check(c.seen.slice(from).filter(e => e.type === 'message.delta').length > 5, 'it came at once')
  // Chats that are open and those that are not come in two lists.
  const lists = await Promise.all([c.request('session.list', {}), c.request('session.list', { scope: 'stored', limit: 10 })])
  const listed = lists.flatMap(l => l.sessions).find((s: any) => s.id === chat)
  check(listed?.title === 'First chat', `in the list: ${JSON.stringify(listed)}`)
})
await it('thinking', async () => {
  const from = c.seen.length, done = await c.turn(chat, '[[reason]]')
  check(done.text === 'The answer is 42.', done.text)
  const thought = c.seen.slice(from).filter(e => /^reasoning\./.test(e.type)).map(e => e.payload.text).join('')
  check(thought.includes('Then I pick one.'), `thoughts: ${thought}`)
})
await it('tool', async () => {
  const from = c.seen.length, done = await c.turn(chat, '[[tools2]]')
  const tools = c.seen.slice(from).filter(e => e.type === 'tool.complete')
  check(tools.length === 2 && done.text.includes('Read me.'), `${tools.length} tools, ${done.text}`)
})
for (const [choice, gone] of [['once', true], ['deny', false]] as const) await it(`tool with approval: ${choice}`, async () => {
  files(); const from = c.seen.length
  await c.submit(chat, '[[danger]]')
  const prompt = await c.event(chat, 'approval.request', from)
  check(prompt.payload.command.includes('rm -rf victim'), JSON.stringify(prompt.payload))
  await c.answer(prompt, choice); await c.event(chat, 'message.complete', from)
  check(existsSync(`${phone.work}/victim`) === !gone, 'the command did not follow the answer')
})
await it('question with choices', async () => {
  const from = c.seen.length, seen = c.asked.length
  await c.submit(chat, '[[clarify2]]')
  const request = await until('the question', () => c.asked[seen])
  const [color, sizes] = request.params.questions
  check(color.choices.length === 3 && sizes.multi_select, JSON.stringify(request.params))
  request.respond({ answers: { [color.qid]: 'green', [sizes.qid]: 'S, L' }, outcome: 'submitted' })
  const done = (await c.event(chat, 'message.complete', from)).payload
  check(done.text.includes('green') && /S.*L/.test(done.text), done.text)
})
await it('stop', async () => {
  const from = c.seen.length
  const runs = async () => (await c.http('GET', `/api/sessions/${chat}`)).is_running
  await c.submit(chat, '[[slow]]'); const first = await c.event(chat, 'message.delta', from)
  check(await runs() === true, 'the details do not say that it runs')
  await c.request('session.interrupt', { session_id: chat, execution_generation: first.execution_generation })
  const done = (await c.event(chat, 'message.complete', from, 5000)).payload
  await until('the details say that it ended', async () => await runs() === false)
  check(done.status === 'interrupted', JSON.stringify(done))
})
await it('steer, queue', async () => {
  const from = c.seen.length
  await c.submit(chat, '[[slowtool]]'); const tool = await c.event(chat, 'tool.start', from)
  const steered = await c.request('session.steer', { session_id: chat, execution_generation: tool.execution_generation, text: 'say hi as well' })
  const queued = await c.request('prompt.submit', { session_id: chat, text: 'queued', submission_id: crypto.randomUUID(), queued: true })
  check(queued.disposition === 'queued' || queued.status === 'queued', JSON.stringify(queued))
  await c.request('session.interrupt', { session_id: chat, execution_generation: tool.execution_generation })
  // What was said during a tool that never ended goes along with the next message.
  const done = await until('the queued message is answered', () => c.seen.slice(from).filter(e => e.type === 'message.complete')[1], 30000)
  check(done.payload.status === 'complete', JSON.stringify(done.payload))
  return `steer: ${steered.status}`
})
await it('a waiting message goes next', async () => {
  const from = c.seen.length, queue = (text: string) => c.submit(chat, text, { queued: true })
  await c.submit(chat, '[[slowtool]]'); await c.event(chat, 'tool.start', from)
  await queue('waits'); const picked = await queue('goes first')
  const row = (await c.request('session.resume', { session_id: chat })).pending.find((p: any) => p.admission_id === picked.admission_id)
  check(row.controls.includes('send_next'), JSON.stringify(row))
  await c.request('prompt.send_queued_next', { session_id: chat, admission_id: picked.admission_id })
  const ends = () => c.seen.slice(from).filter(e => e.type === 'message.complete').map(e => e.payload)
  await until('all are answered', () => ends().length === 3, 30000)
  check(ends()[0].status === 'interrupted' && /goes first/.test(ends()[1].text) && /waits/.test(ends()[2].text), JSON.stringify(ends()))
})
await it('second client on the same chat', async () => {
  files(); const other = await new Client(phone.base, { token: phone.key }, undefined, { name: 'second', version: '1', kind: 'mobile' }).open()
  const shared = await c.create(); await other.request('session.resume', { session_id: shared, display_projection: true })
  const from = other.seen.length, mine = c.seen.length
  await c.submit(shared, '[[danger2]]')
  const prompt = await other.event(shared, 'approval.request', from); await c.event(shared, 'approval.request', mine)
  await other.answer(prompt, 'once')
  await c.event(shared, 'approval.settled', mine)
  const late = await c.answer(prompt, 'deny').then((r: any) => r.resolved ?? r.status ?? JSON.stringify(r), (e: any) => e.code)
  const second = await until('the second question', () => c.seen.slice(mine).filter(e => e.type === 'approval.request' && e.session_id === shared)[1])
  await c.answer(second, 'session')
  await other.event(shared, 'message.complete', from); await c.event(shared, 'message.complete', mine)
  other.close()
  check(late === 'already_resolved', `the late answer: ${late}`)
})
await it('tool with approval: always', async () => {
  const fresh = await c.create(); files(); let from = c.seen.length
  await c.submit(fresh, '[[danger]]')
  const prompt = await c.event(fresh, 'approval.request', from)
  const choices = prompt.payload.choices
  check(choices.includes('always'), `choices: ${choices}`)
  await c.answer(prompt, 'always'); await c.event(fresh, 'message.complete', from)
  files(); from = c.seen.length
  const again = await c.create(); await c.turn(again, '[[danger]]')
  check(!c.seen.slice(from).some(e => e.type === 'approval.request'), 'it was asked again')
})
for (const [name, seconds] of [['5 s', 5], ['10 minutes', Number(process.env.LONG_CUT ?? 600)]] as const) await it(`network gone for ${name}`, async () => {
  const s = await c.create(), from = c.seen.length
  await c.submit(s, '[[slow]]'); await c.event(s, 'message.delta', from)
  phone.cut(); await sleep(seconds * 1000)
  phone.heal(); c.close('the network came back'); await c.open()
  await c.request('session.resume', { session_id: s, display_projection: true })
  const done = (await c.event(s, 'message.complete', from, 40000)).payload
  const history = await c.request('session.transcript', { session_id: s, limit: 10 })
  check(JSON.stringify(history).includes('word200'), 'the answer is not in the chat')
  if (seconds < 30) check(c.streamed(s, from).trim() === done.text.trim(), 'the pieces are not the answer')
  return seconds === 600 || seconds === 5 ? undefined : `ran with ${seconds} s`
})
await it('restart of the phone during a turn', async () => {
  const s = await c.create(), from = c.seen.length
  await c.submit(s, '[[slow]]'); await c.event(s, 'message.delta', from); await sleep(1500)
  await phone.restart(); c.close('gone'); await c.open()
  const back = c.seen.length, now = await c.request('session.resume', { session_id: s, display_projection: true })
  const done = (await c.event(s, 'message.complete', back, 40000)).payload
  check(done.status === 'complete' && done.text.includes('word200'), JSON.stringify(done).slice(0, 400))
  const rows = (await c.request('session.transcript', { session_id: s, limit: 10 })).rows
  check(rows.filter((r: any) => r.role === 'user').length === 1, `rows: ${JSON.stringify(rows).slice(0, 500)}`)
  check((await c.turn(s, 'and on')).text.includes('and on'), 'the chat does not go on')
  return 'the answer was written again from the start'
})
await it('pictures and files to the agent', async () => {
  const s = await c.create(), square = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=='
  const image = await c.request('image.attach_bytes', { session_id: s, content_base64: square, filename: 'dot.png' })
  const done = await c.turn(s, 'What is this?', { attachments: [{ path: image.path, mime: image.mime }] })
  // The model of this test cannot see, so it is told the name.
  check(done.text.includes('(1 pictures)') || done.text.includes('"dot.png" (image/png'), done.text)
  const back = await c.raw('GET', `/api/media?path=${encodeURIComponent(image.path)}&session_id=${s}`)
  return `the picture again: ${back.status}`
})
await it('a file with the path of another one', async () => {
  files(); const s = await c.create(), path = `${process.env.TARGET === 'hermes' ? phone.work : '/workspace'}/readme.txt`
  const attach = (text: string) => c.request('file.attach', { session_id: s, path, name: 'readme.txt', data_url: `data:text/plain;base64,${btoa(text)}` })
  const same = await attach('Read me.\n'), other = await attach('Not me.\n')
  check(!same.uploaded && other.uploaded, `the same bytes: ${JSON.stringify(same)}, others: ${JSON.stringify(other)}`)
})
await it('slash commands', async () => {
  const s = await c.create(); const catalog = await c.request('commands.catalog', { session_id: s })
  const said: string[] = []
  for (const command of ['/status', '/help', '/usage', '/model', '/title Renamed', '/new']) {
    const r = await c.request('slash.exec', { session_id: s, command }).then((x: any) => x.output ?? JSON.stringify(x), (e: any) => `${e.code} ${e.message}`)
    said.push(`${command}: ${String(r).split('\n')[0].slice(0, 60)}`)
  }
  check(await c.refused('slash.exec', { session_id: s, command: '/nope' }), '/nope')
  return `${catalog.pairs?.length ?? '?'} commands; ${said.join('; ')}`
})
await it('profiles', async () => {
  await c.http('POST', '/api/profiles', { name: 'work' })
  const names = async () => (await c.http('GET', '/api/profiles')).profiles.map((p: any) => p.name)
  check((await names()).includes('work'), `${await names()}`)
  await c.http('POST', '/api/profiles/active', { name: 'work' })
  check((await c.http('GET', '/api/profiles/active')).active === 'work', 'not active')
  const r = await c.raw('PATCH', '/api/profiles/work', { new_name: 'office' })
  await c.http('POST', '/api/profiles/active', { name: 'default' })
  const left = (await names()).filter((n: string) => n !== 'default')
  for (const name of left) await c.http('DELETE', `/api/profiles/${name}`)
  check((await names()).join() === 'default', `${await names()}`)
  return `rename: ${r.status} ${(await r.text()).slice(0, 200)}`
})
await it('routines', async () => {
  const job = await c.request('cron.manage', { action: 'add', name: 'Check', schedule: 'every 60m', prompt: 'say hi' })
  const id = job.job_id ?? job.job?.id
  check((await c.http('GET', '/api/cron/jobs')).some((j: any) => j.id === id), 'not listed')
  await c.http('PUT', `/api/cron/jobs/${id}`, { updates: { name: 'Check 2' } })
  await c.http('POST', `/api/cron/jobs/${id}/pause`); await c.http('POST', `/api/cron/jobs/${id}/resume`)
  await c.http('POST', `/api/cron/jobs/${id}/trigger`)
  await until('it ran', async () => (await c.http('GET', `/api/cron/jobs/${id}/runs`)).runs?.length)
  await c.http('DELETE', `/api/cron/jobs/${id}`)
})
await it('skills', async () => {
  const skills = await c.http('GET', '/api/skills'); check(skills.length > 0, 'no skills')
  await c.http('PUT', '/api/skills/toggle', { name: skills[0].name, enabled: false })
  check((await c.http('GET', '/api/skills')).find((s: any) => s.name === skills[0].name).enabled === false, 'still on')
  await c.http('PUT', '/api/skills/toggle', { name: skills[0].name, enabled: true })
  return `${skills.length} skills`
})
await it('models', async () => {
  const options = await c.request('model.options', {}); const providers = options.providers.filter((p: any) => p.models?.length)
  check(providers.length, JSON.stringify(options).slice(0, 300))
  const s = await c.create()
  const r = await c.mutate(s, 'model', { model: 'mock-2-reasoning', provider: providers[0].slug })
  check((await c.request('session.info', { session_id: s })).model?.includes('mock-2'), JSON.stringify(r).slice(0, 200))
  return `${providers.map((p: any) => `${p.slug}: ${p.models.length}`).join(', ')}`
})
await it('usage', async () => {
  const usage = await c.http('GET', '/api/analytics/usage?days=7')
  check(usage.totals?.total_sessions > 0 || usage.daily?.length, JSON.stringify(usage).slice(0, 300))
})
c.close(); await phone.stop()
finish()
