// `hermes chat` pointed at the phone: one question, a conversation, resume.
import { existsSync, writeFileSync } from 'node:fs'
import { Screen, check, finish, gateway, hermesHome, run, scenario, sleep, until } from './lab.mts'

const phone = await gateway()
const it = (feature: string, body: () => Promise<string | void>) => scenario('hermes chat', feature, body)
const env = { ...hermesHome('cli'), HERMES_TUI_GATEWAY_URL: phone.socket }
const cwd = `${env.HOME}/cwd`
const hermes = async (...args: string[]) => {
  const said = await run(['hermes', ...args], { env, cwd })
  writeFileSync(`${process.env.OUT}/cli-last.txt`, said.text)
  return said
}
const chats = async () => (await (await fetch(`${phone.base}/api/sessions?limit=50`, { headers: { Authorization: `Bearer ${phone.key}` } })).json()).sessions
phone.file('victim/f', 'x'); phone.file('readme.txt', 'Read me.\n')

let id = ''
await it('one question', async () => {
  const { code, text } = await hermes('chat', '-q', 'What is on my list?')
  check(code === 0 && /Mock reply to: What is on my list\?/.test(text), `${code}: ${text}`)
})
await it('one question, only the answer', async () => {
  const { code, text } = await hermes('chat', '-Q', '-q', 'Hello there')
  check(code === 0 && /Mock reply to: Hello there/.test(text), `${code}: ${text}`)
  id = (await chats()).find((chat: any) => /Hello there/.test(chat.preview ?? chat.title ?? ''))?.id ?? (await chats())[0].id
})
await it('resume with a second question', async () => {
  // It looks only into the folder of its own computer, with a real Hermes as well.
  const { code, text } = await hermes('chat', '--resume', id, '-Q', '-q', 'And again')
  check(code === 1 && /Session not found/.test(text), `${code}: ${text}`)
  return 'not possible with a gateway elsewhere; `hermes --tui --resume <id>` does it'
})
await it('one question with a tool', async () => {
  const { code, text } = await hermes('chat', '-Q', '-q', '[[tools2]]')
  check(code === 0 && /Read me/.test(text), `${code}: ${text}`)
})
await it('one question that needs approval', async () => {
  const going = hermes('chat', '-Q', '-q', '[[danger]]')
  if (process.env.TARGET === 'hermes') { await going; check(existsSync(`${phone.work}/victim`), 'it ran without a yes'); return 'refused at once' }
  await until('the phone asks', async () => { const from = phone.lines.length; await phone.say('approve once', 'approved').catch(() => {}); return phone.lines.slice(from).some(l => l.event === 'approved') }, 30000)
  const { code, text } = await going
  check(code === 0 && !existsSync(`${phone.work}/victim`), `${code}: ${text}`)
  return 'the owner answers on the phone; a Hermes computer refuses such a tool at once'
})
await it('JSON for programs', async () => {
  const { code, text } = await hermes('chat', '--format', 'stream-json', '-q', 'As JSON')
  const lines = text.split('\n').filter(line => line.startsWith('{')).map(line => JSON.parse(line))
  check(code === 0 && lines.length > 1 && /Mock reply to: As JSON/.test(text), `${code}: ${text}`)
})
await it('picture with a question', async () => {
  const png = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=='
  writeFileSync(`${cwd}/dot.png`, Buffer.from(png, 'base64'))
  const { code, text } = await hermes('chat', '-Q', '--image', `${cwd}/dot.png`, '-q', 'What is this?')
  check(code === 0 && /image/i.test(text), `${code}: ${text}`)
})
await it('hermes -z', async () => {
  // It approves everything by itself, which Hermes allows only on its own computer.
  const { code, text } = await hermes('-z', 'Hello')
  check(code !== 0 && /invalid_params/.test(text), `${code}: ${text}`)
  return 'refused, by Hermes on another computer as well: it would approve everything by itself'
})

let s = new Screen(['hermes', 'chat'], env, cwd)
const answered = async (words: string) => { await s.enter(words); await s.wait(`Mock reply to: ${words}`) }
await it('a conversation', async () => {
  await s.wait('❯', 40000); await sleep(500); await answered('first line'); await answered('second line'); await s.save('cli-conversation')
})
await it('conversation: approval', async () => {
  phone.file('victim/f', 'x'); await s.enter('[[danger]]'); await s.wait('[Aa]llow|[Aa]pprov').finally(() => s.save('cli-approval')); await sleep(700); await s.key('enter')
  await until('the folder is gone', () => !existsSync(`${phone.work}/victim`))
})
await it('conversation: question with choices', async () => {
  await s.enter('[[clarify]]'); await s.wait('blue').finally(() => s.save('cli-question')); await s.key('enter')
  await s.wait('Last tool result').finally(() => s.save('cli-answered'))
})
await it('conversation: slash commands', async () => {
  for (const line of ['/status', '/usage', '/title Named here', '/help', '/model', '/history']) {
    await s.enter(line); await sleep(1500); await s.save(`cli-command-${line.slice(1).split(' ')[0]}`)
  }
  check(/Session title queued/.test(await s.text()), 'the commands gave no answer')
  return '/title stays in the terminal and does not reach the gateway, with a real Hermes as well'
})
await s.end(); await phone.stop()
finish()
