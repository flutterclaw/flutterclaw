// `hermes --tui` pointed at the phone, as docs/connect.md tells it.
import { existsSync } from 'node:fs'
import { Screen, check, finish, gateway, hermesHome, scenario, sleep, until } from './lab.mts'

const phone = await gateway()
const it = (feature: string, body: () => Promise<string | void>) => scenario('hermes --tui', feature, body)
const env = { ...hermesHome('tui'), HERMES_TUI_GATEWAY_URL: phone.socket }
const open = (...more: string[]) => new Screen(['hermes', '--tui', ...more], env, `${env.HOME}/cwd`)
const files = () => { phone.file('victim/f', 'x'); phone.file('victim2/f', 'x'); phone.file('readme.txt', 'Read me.\n') }
const ready = '─ ready │'
files()
let s = open()

await it('sign in with an access key, new chat', async () => { await s.wait(ready, 40000); await s.save('tui-1-start') })
await it('streaming', async () => {
  await s.enter('[[markdown]] please'); await s.wait('item 2[\\s\\S]*' + ready); await s.save('tui-2-answer')
})
await it('thinking', async () => { await s.enter('[[reason]]'); await s.wait('The answer is 42[\\s\\S]*' + ready) })
await it('tool', async () => { await s.enter('[[tools2]]'); await s.wait('Read me\\.[\\s\\S]*' + ready) })
await it('tool with approval: once, deny', async () => {
  await s.enter('[[danger]]'); await s.wait('approval required'); await s.save('tui-3-approval')
  await sleep(700); await s.key('enter') // It takes no yes in the first half second.
  await until('the folder is gone', () => !existsSync(`${phone.work}/victim`)); await s.wait(ready)
  files(); await s.enter('[[danger]]'); await s.wait('approval required'); await s.type('4'); await s.wait(ready)
  check(existsSync(`${phone.work}/victim`), 'it ran although it was denied')
})
await it('question with choices', async () => {
  await s.enter('[[clarify2]]'); await s.wait('ask 2 questions'); await s.save('tui-4-question')
  await s.type('2'); await s.wait('1/2 answered'); await s.type('1'); await s.key('enter'); await sleep(500)
  const now = await s.text(); if (/1\/2 answered/.test(now)) await s.key('enter')
  await s.wait('user_response":\\s*"green[\\s\\S]*' + ready); await s.save('tui-5-answered')
})
await it('stop', async () => {
  await s.enter('[[slow]] a'); await s.wait('word5 '); await s.key('ctrl-c'); await s.wait('interrupt[\\s\\S]*' + ready).finally(() => s.save('tui-6-stopped'))
})
await it('steer, queue', async () => {
  await s.enter('[[slowtool]]'); await s.wait('sleep 20'); await s.enter('/steer say hi as well'); await sleep(1500); await s.save('tui-7-steered')
  await s.enter('and this later'); await sleep(1500); await s.save('tui-8-queued')
  await s.wait('and this later[\\s\\S]*' + ready, 40000); await sleep(3000); await s.save('tui-9-after')
})
await it('slash commands', async () => {
  for (const line of ['/status', '/usage', '/title A new name', '/reasoning high', '/skills', '/tools', '/help', '/history', '/undo', '/compress', '/personality', '/fast', '/branch', '/agents', '/bg [[tool]]', '/btw what is this', '/save', '/voice', '/plugins', '/new']) {
    await s.enter(line); await sleep(1800); await s.save(`tui-command-${line.slice(1).split(' ')[0]}`); await s.key('esc'); await sleep(300)
  }
  await s.wait(ready)
})
await it('model', async () => {
  await s.enter('/model'); await s.wait('Select provider'); await s.key('enter'); await s.wait('mock-2-reasoning'); await s.save('tui-model')
  await s.key('down'); await s.key('enter'); await sleep(1000); await s.save('tui-model-2'); await s.key('enter'); await s.wait('ready │ mock 2')
})
await it('end and resume', async () => {
  await s.enter('something to remember'); await s.wait('Mock reply to: something[\\s\\S]*' + ready)
  await s.key('ctrl-c'); await s.key('ctrl-c'); await sleep(1500); await s.save('tui-end'); await s.end()
  // `--continue` looks into the folder of this computer; the chats are on the phone, so it takes the id.
  const list = await (await fetch(`${phone.base}/api/sessions?limit=50&order=recent`, { headers: { Authorization: `Bearer ${phone.key}` } })).json()
  s = open('--resume', list.sessions[0].id); await s.wait('Mock reply to: something[\\s\\S]*' + ready, 40000); await s.save('tui-resumed')
  await s.enter('and more'); await s.wait('Mock reply to: and more')
})
for (const [name, seconds] of [['5 s', 5], ['10 minutes', Number(process.env.LONG_CUT ?? 600)]] as const) await it(`network gone for ${name}`, async () => {
  await s.enter(`[[slow]] ${seconds}`); await s.wait('word5 '); phone.cut(); await sleep(seconds * 1000); await s.save(`tui-cut-${seconds}`); phone.heal()
  await s.wait('word200[\\s\\S]*' + ready, 90000); await s.save(`tui-healed-${seconds}`)
  await s.enter(`back ${seconds}`); await s.wait(`Mock reply to: back ${seconds}`)
  if (seconds !== 5 && seconds !== 600) return `ran with ${seconds} s`
})
await it('restart of the phone during a turn', async () => {
  await s.enter('[[slow]] once more'); await s.wait('once more[\\s\\S]*word5 '); await phone.restart()
  await s.wait('once more[\\s\\S]*word200[\\s\\S]*' + ready, 90000); await s.save('tui-restarted')
  await s.enter('still there'); await s.wait('Mock reply to: still there')
})
await s.end(); await phone.stop()
finish()
