// Hermes Desktop and `hermes --tui` on one chat, and the owner at the phone: what
// one of them does, the others must show. Look at the pictures and the texts of
// the terminal, which have the same names.
import { existsSync, readFileSync } from 'node:fs'
import { Client } from './gateway.mts'
import { OUT, Screen, check, finish, gateway, hermesHome, scenario, sleep, until } from './lab.mts'
import { desktop, shot } from './browser.mts'
import { drive } from './drive.mts'

const phone = await gateway(), isPhone = process.env.TARGET !== 'hermes'
const files = () => { phone.file('victim/f', 'x'); phone.file('victim2/f', 'x') }
files()
const app = await desktop('together'), p = app.page
const { seen, text, label, button, chatWith, send, turn, idle, machine, saved } = drive(p)
const env = { ...hermesHome('tui'), HERMES_TUI_GATEWAY_URL: phone.socket }
const other = await new Client(phone.base, { token: phone.key }).open()

await machine('My phone', phone.base); await button('Session token').click()
await p.locator('input[type=password]:visible').last().fill(phone.key); await saved('My phone')
await chatWith(isPhone ? 'FlutterClaw' : 'My phone'); await turn('hello from the window'); await idle()
const id = (await until('the chat', async () => (await other.request('session.list', { limit: 20, include_hidden: true })).sessions))[0].id
const tui = new Screen(['hermes', '--tui', '--resume', id], env, `${env.HOME}/cwd`), ready = '[\\s\\S]*─ ready │'
await tui.wait(`hello from the window${ready}`, 40000)

const both = async (name: string) => { await shot(p, name); await tui.save(name) }
const it = (feature: string, body: () => Promise<string | void>) => scenario('Desktop and TUI', feature, async () => {
  try { return await body() } catch (e) { await both(`failed-${feature.replace(/\W+/g, '-')}`).catch(() => {}); await button('Stop').click({ timeout: 500 }).catch(() => {}); throw e }
})
const count = (words: string, part: string) => words.split(part).length - 1
const card = () => button(/^Run/).isVisible()
const isThere = () => existsSync(`${phone.work}/victim`)

await it('what one says, the other shows', async () => {
  await tui.enter('from the terminal'); await seen(/Mock reply to: from the terminal/); await tui.wait(`Mock reply to: from the terminal${ready}`)
  await turn('from the window'); await tui.wait(`Mock reply to: from the window${ready}`); await both('both')
  const all = await text(); for (const place of ['terminal', 'window']) check(count(all, `Mock reply to: from the ${place}`) === 1, `the answer to the ${place} is there twice`)
})
await it('permission answered in the terminal, in the window and on the phone', async () => {
  files(); await send('[[danger]] one'); await tui.wait('approval required'); await until('the card', card); await both('asked'); await sleep(700); await tui.key('enter')
  await until('the folder is gone', () => !isThere()); await idle(); await sleep(800); check(!await card(), 'the card stays in Desktop')
  files(); await tui.enter('[[danger]] two'); await tui.wait('approval required'); await until('the card', card); await label('Reject').last().click(); await tui.wait(`two[\\s\\S]*Last tool result${ready}`); check(isThere(), 'it ran')
  if (!isPhone) return
  await send('[[danger]] three'); await tui.wait('approval required'); await until('the card', card); await phone.say('approve once', 'approved')
  await until('the folder is gone', () => !isThere()); await idle(); await tui.wait(`three[\\s\\S]*Last tool result${ready}`); await sleep(500); check(!await card(), 'the card stays in Desktop'); await both('answered')
})
await it('stopped by the other', async () => {
  await send('[[slow]] stop me'); await tui.wait('stop me[\\s\\S]*word5 '); await tui.key('ctrl-c'); await idle(); await tui.wait(ready.slice(7))
  await tui.enter('[[slow]] and me'); await seen(/and me[^]*word5 /); await button('Stop').click(); await tui.wait(ready.slice(7)); await idle(); await both('stopped')
})
await it('another model during an answer', async () => {
  const modelOf = (words: string) => readFileSync(`${OUT}/model.jsonl`, 'utf8').trim().split('\n').map(l => JSON.parse(l).body).findLast(b => JSON.stringify(b.messages.at(-1)).includes(words))?.model
  await send('[[slow]] go on'); await seen(/go on[^]*word5 /); await label('Mock 1').last().click(); await sleep(1200); await label('Mock 2 Reasoning').last().click()
  await seen(/applies from your next message/); await both('model-in-the-window'); await seen(/go on[^]*word200/, 60000); await idle()
  await turn('who answers'); await idle(); check(modelOf('who answers') === 'mock-2-reasoning', `${modelOf('who answers')} answered`)
  await tui.enter('[[slow]] once more'); await tui.wait('once more[\\s\\S]*word5 '); await tui.enter('/model mock-1'); await tui.wait('applies next turn'); await both('model-in-the-terminal')
  await tui.wait(`once more[\\s\\S]*word200${ready}`, 60000); await idle(); await turn('and now'); await idle(); check(modelOf('and now') === 'mock-1', `${modelOf('and now')} answered`)
})
await it('a card, and a message, over a cut', async () => {
  files(); await send('[[danger]] over the gap'); await tui.wait('approval required'); phone.cut(); await sleep(5000); phone.heal(); await sleep(3000)
  await until('the card', card); await button(/^Run/).click(); await until('the folder is gone', () => !isThere(), 40000); await idle(); await tui.wait(`over the gap[\\s\\S]*Last tool result${ready}`, 60000)
  phone.cut(); await sleep(1500); await send('said into nothing'); await sleep(40000); await both('unreachable'); phone.heal()
  await seen(/Mock reply to: said into nothing/, 90000); await idle(); await tui.wait(`Mock reply to: said into nothing${ready}`, 60000)
  check(count(await text(), 'Mock reply to: said into nothing') === 1, 'it was answered twice'); await both('reachable')
})
if (isPhone) await it('restart while a command waits for permission and a message for its turn', async () => {
  files(); await send('[[danger]] and then'); await tui.wait('approval required'); await send('waiting for my turn'); await sleep(1500)
  await phone.restart(); await sleep(8000); await both('asked-again'); check(isThere(), 'it ran without permission')
  await until('the card', card); await button(/^Run/).click(); await seen(/and then[^]*Last tool result: \(no output\)[^]*Mock reply to: waiting for my turn/, 60000); await idle()
  check(!isThere(), 'it did not run'); await tui.wait(`Mock reply to: waiting for my turn${ready}`, 60000); await both('after-the-restart')
})
await tui.end(); other.close(); await app.end(); await phone.stop()
finish()
