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
  const before = (await chats()).length
  const { code, text } = await hermes('chat', '--resume', id, '-Q', '-q', 'And again')
  check(code === 0 && /Mock reply to: And again/.test(text), `${code}: ${text}`)
  check((await chats()).length === before, 'it started another chat')
})
await it('one question with a tool', async () => {
  const { code, text } = await hermes('chat', '-Q', '-q', '[[tools2]]')
  check(code === 0 && /Read me/.test(text), `${code}: ${text}`)
})
await it('one question that needs approval', async () => {
  // Nobody sits in front of a script: Hermes refuses such a tool then, and so does the phone.
  const { code, text } = await hermes('chat', '-Q', '-q', '[[danger]]')
  check(existsSync(`${phone.work}/victim`), 'it ran without a yes')
  return `exit code ${code}, the tool is refused: ${text.replace(/\s+/g, ' ').slice(0, 160)}`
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
  await s.enter('[[danger]]'); await s.wait('[Aa]llow|[Aa]pprov').finally(() => s.save('cli-approval')); await s.key('enter')
  await until('the folder is gone', () => !existsSync(`${phone.work}/victim`))
})
await it('conversation: question with choices', async () => {
  await s.enter('[[clarify]]'); await s.wait('blue').finally(() => s.save('cli-question')); await s.key('enter')
  await s.wait('Last tool result').finally(() => s.save('cli-answered'))
})
await it('conversation: slash commands', async () => {
  for (const line of ['/status', '/usage', '/title Named here', '/help', '/model', '/history']) {
    await s.enter(line); await sleep(1500); await s.save(`cli-command-${line.slice(1).split(' ')[0]}`); await s.key('esc'); await sleep(300)
  }
  check((await chats()).some((chat: any) => chat.title === 'Named here'), 'the title did not change')
})
await s.end(); await phone.stop()
finish()
