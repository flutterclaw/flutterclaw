// Hermes Desktop, the real build, driven by what a person sees and clicks. Look
// at the pictures it leaves in $OUT/shots.
import { existsSync, mkdirSync, writeFileSync } from 'node:fs'
import { Client } from './gateway.mts'
import { OUT, check, finish, gateway, scenario, sleep, until } from './lab.mts'
import { browse, desktop, endBrowser, shot } from './browser.mts'

const phone = await gateway(), isPhone = process.env.TARGET !== 'hermes'
const it = (feature: string, body: () => Promise<string | void>) => scenario('Hermes Desktop', feature, async () => {
  try { return await body() } catch (e) { await shot(p, 'failed').catch(() => {}); throw e }
})
const files = () => { phone.file('victim/f', 'x'); phone.file('victim2/f', 'x'); phone.file('readme.txt', 'Read me.\n') }
const agent = isPhone ? 'FlutterClaw' : 'My phone'
files()
const app = await desktop('desktop'), p = app.page

// What is on the screen, in one line, and waiting for it.
const text = async () => (await p.locator('body').innerText()).replace(/\s*\n\s*/g, ' | ')
const dialog = p.locator('[role=dialog]:visible')
const seen = (words: RegExp, ms = 20000) => until(`on the screen: ${words}`, async () => words.test(await text()), ms).catch(async e => { throw new Error(`${e.message}\n${(await text()).slice(-700)}`) })
const label = (words: string) => p.locator(`text="${words}" >> visible=true`)
const button = (name: string | RegExp) => p.getByRole('button', { name, exact: typeof name === 'string' }).last()
/** Closes whatever lies on top. */
async function clear() {
  for (let i = 0; i < 6 && await p.locator('[role=dialog]:visible, [data-scroll-locked]').count(); i++) {
    await p.keyboard.press('Escape'); await sleep(400)
    await button('Close').click({ timeout: 600 }).catch(() => {}); await sleep(300)
  }
}
async function area(name: string) { await clear(); await p.getByText(name, { exact: true }).first().click(); await sleep(1500) }
async function chatWith(name: string) { await area('Chats'); await label(name).first().click(); await sleep(2500) }
/** One of the pages about an agent. */
async function about(name: string, section: string) {
  await area('Agents'); await label(name).last().click(); await sleep(1500)
  await button('Open agent').click({ timeout: 1500 }).catch(() => {})
  await button(new RegExp(`^${section}`)).click(); await sleep(1500)
}
const composer = p.locator('[data-slot="composer-rich-input"]:visible').last()
async function send(words: string) { await composer.click(); await p.keyboard.type(words); await p.keyboard.press('Enter') }
async function turn(words: string, answer = `Mock reply to: ${words}`) {
  await send(words); await seen(new RegExp(answer.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')))
}
const idle = () => until('the answer has ended', async () => !await button('Stop').isVisible(), 60000)
/** Notices of the app about something that went wrong. */
const complaints = async () => (await text()).match(/(Could not|Couldn’t|failed|No such API|unknown method)[^|]*/gi) ?? []
async function drop(...paths: string[]) {
  const box = (await composer.boundingBox())!, cdp = await p.context().newCDPSession(p)
  for (const type of ['dragEnter', 'dragOver', 'drop'] as const) {
    await cdp.send('Input.dispatchDragEvent', { type, x: box.x + 20, y: box.y + 8, data: { items: [], files: paths, dragOperationsMask: 1 } }); await sleep(200)
  }
  await cdp.detach()
}
async function machine(name: string, address: string) {
  await until('the machines', async () => {
    await p.getByText('Settings', { exact: true }).first().click({ timeout: 2000 }).catch(() => {})
    return p.getByText('Machines', { exact: true }).first().click({ timeout: 2000 }).then(() => true, () => false)
  }, 120000)
  await p.getByText('Add machine', { exact: true }).click(); await p.getByText('Remote machine', { exact: true }).last().click()
  await p.getByPlaceholder('Homelab', { exact: true }).fill(name); await p.getByLabel('Machine URL').fill(address); await p.keyboard.press('Tab'); await sleep(2500)
}
const saved = async (name: string) => { await button('Save connection').click(); await seen(new RegExp(`${name} \\|[^|]*(v2\\.0\\.0|v1\\.0\\.6)[^|]*\\| Connected`), 30000) }

if (isPhone) await it('sign in with the browser and the number on the phone', async () => {
  await machine('My phone', phone.base); await button('Sign in').click(); await button(/Sign in with FlutterClaw/).click(); await shot(p, 'sign-in')
  const from = phone.lines.length, page = await browse(await until('the page opens', () => app.links()[0]))
  const shown = (await page.locator('.code').innerText()).trim(); await shot(page, 'number')
  await phone.next('sign_in', from).catch(() => {}); await phone.say(`sign-in ${shown}`, 'signed_in')
  await sleep(1500); await shot(page, 'number-done'); await saved('My phone'); await shot(p, 'machine')
})
await it('sign in with an access key', async () => {
  if (isPhone) return 'below, on a second window'
  await machine('My phone', phone.base); await button('Session token').click(); await p.locator('input[type=password]:visible').last().fill(phone.key); await saved('My phone')
})
await it('list, new chat, streaming', async () => {
  await chatWith(agent); await turn('hello there'); await idle()
  await send('[[slow]] first'); await seen(/word5 /); await shot(p, 'streaming'); await seen(/word200/, 60000); await idle()
  await seen(/1 chat/); await shot(p, 'chat')
})
await it('text with marks, thinking', async () => {
  await turn('[[markdown]] please', 'item 2'); await idle(); await shot(p, 'markdown')
  await turn('[[reason]] think', 'The answer is 42'); await idle(); await shot(p, 'thinking')
})
await it('tool', async () => { await turn('[[tools2]] read', 'Read me.'); await idle(); await shot(p, 'tools') })
await it('tool with approval: once, deny, always', async () => {
  await send('[[danger]] one'); await until('it asks', () => button(/^Run/).isVisible()); await shot(p, 'approval')
  await button(/^Run/).click(); await until('the folder is gone', () => !existsSync(`${phone.work}/victim`)); await idle(); await shot(p, 'approved')
  files(); await send('[[danger]] two'); await until('it asks', () => label('Reject').last().isVisible()); await label('Reject').last().click(); await idle(); await sleep(1000); await shot(p, 'rejected')
  check(existsSync(`${phone.work}/victim`), 'it ran although it was denied')
  await send('[[danger]] three'); await until('it asks', () => button(/^Run/).isVisible())
  await p.getByRole('button', { name: /more|options|approval/i }).last().click({ timeout: 1500 }).catch(() => {}); await label('Always allow…').last().click(); await sleep(800); await shot(p, 'always')
  await button(/^Always allow/).click({ timeout: 2500 }).catch(() => {})
  await until('the folder is gone', () => !existsSync(`${phone.work}/victim`)); await idle()
  files(); await send('[[danger]] four'); await until('it runs without asking', () => !existsSync(`${phone.work}/victim`)); await idle()
})
await it('question with choices', async () => {
  await send('[[clarify2]] ask'); await seen(/green/); await shot(p, 'question')
  await label('green').last().click(); await sleep(500)
  for (let i = 0; i < 4 && await p.getByRole('button', { name: /continue|next|confirm|submit/i }).last().isVisible(); i++) {
    await p.getByRole('button', { name: /continue|next|confirm|submit/i }).last().click({ timeout: 2000 }).catch(() => {}); await sleep(600)
    await p.locator('[role=radio]:visible, [role=option]:visible, [role=checkbox]:visible').first().click({ timeout: 800 }).catch(() => {}); await sleep(300)
  }
  await idle(); await seen(/user_response[^|]*green/); await shot(p, 'answered')
})
await it('stop', async () => { await send('[[slow]] long'); await seen(/word5 [\s\S]*$/); await sleep(1500); await button('Stop').click(); await idle(); await sleep(800); await shot(p, 'stopped') })
await it('steer and queue', async () => {
  await send('[[slowtool]] wait'); await until('it works', () => button('Stop').isVisible()); await sleep(2500)
  await send('and this later'); await sleep(1200); await shot(p, 'queued')
  await seen(/Mock reply to: [^|]*and this later/, 60000); await idle(); await shot(p, 'after-queue')
})
await it('change a message, branch', async () => {
  await turn('before it'); await idle(); await button('Edit message').click({ force: true }); await sleep(800)
  await p.keyboard.press('Control+A'); await p.keyboard.type('after it'); await p.keyboard.press('Enter'); await seen(/Mock reply to: after it/); await idle(); await shot(p, 'edited')
  check(!(await text()).includes('Mock reply to: before it'), 'the old answer is still there')
  await button('Branch in new chat').click({ force: true }); await seen(/2 chats/); await turn('in the branch'); await idle(); await shot(p, 'branch')
})
await it('pictures and files to the agent', async () => {
  mkdirSync(`${OUT}/send`, { recursive: true })
  writeFileSync(`${OUT}/send/dot.png`, Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAoAAAAKCAIAAAACUFjqAAAAEklEQVR4nGP8z4APMOGVHbHSAEEsAROxCnMTAAAAAElFTkSuQmCC', 'base64')); writeFileSync(`${OUT}/send/note.txt`, 'A note from the computer.\n')
  await drop(`${OUT}/send/dot.png`, `${OUT}/send/note.txt`); await sleep(2500); await shot(p, 'attached')
  await turn('look at these', 'note.txt'); await idle(); await shot(p, 'sent-files')
  check((await complaints()).length === 0, (await complaints()).join())
})
await it('pictures and files from the agent', async () => {
  await turn('[[picture]] paint', 'Here it is.'); await idle(); await sleep(1500); await shot(p, 'picture-back')
  await turn('[[file]] write', 'The table.'); await idle(); await sleep(1500); await shot(p, 'file-back')
})
await it('slash commands', async () => {
  await composer.click(); await p.keyboard.type('/'); await sleep(1200); await shot(p, 'commands'); await p.keyboard.press('Backspace')
  for (const line of ['/status', '/usage', '/title A new name', '/reasoning high', '/skills', '/help', '/undo', '/compress', '/btw what is this', '/background [[tool]] go']) {
    await composer.click(); await p.keyboard.type(line); await sleep(400); await p.keyboard.press('Escape'); await p.keyboard.press('Enter'); await sleep(2500); await shot(p, `command-${line.slice(1).split(' ')[0]}`); await p.keyboard.press('Escape')
    await composer.click(); await p.keyboard.press('Control+A'); await p.keyboard.press('Backspace')
  }
  check((await complaints()).length === 0, (await complaints()).join())
})
await it('model', async () => {
  await label('Mock 1').last().click(); await sleep(1500); await shot(p, 'models'); await label('Mock 2 Reasoning').last().click(); await sleep(1500); await p.keyboard.press('Escape')
  await turn('with the other model'); await idle(); await shot(p, 'other-model'); check((await text()).includes('Mock 2 Reasoning'), 'the model did not change')
})
await it('a second client in the same chat', async () => {
  const other = await new Client(phone.base, { token: phone.key }).open(), list = await other.request('session.list', { limit: 20 })
  const id = list.sessions[0].id; await other.request('session.resume', { session_id: id })
  await turn('said on the computer'); await idle(); await other.event(id, 'message.complete')
  await other.turn(id, 'said elsewhere'); await seen(/Mock reply to: said elsewhere/); await shot(p, 'two-clients'); other.close()
})
for (const [name, seconds] of [['5 s', 5], ['10 minutes', Number(process.env.LONG_CUT ?? 600)]] as const) await it(`network gone for ${name}`, async () => {
  await send(`[[slow]] ${seconds}`); await sleep(2500); phone.cut(); await sleep(seconds * 1000); await shot(p, `cut-${seconds}`); phone.heal()
  await until('the end of the answer', async () => (await text()).split('word200').length > 1 && !await button('Stop').isVisible(), 120000); await shot(p, `healed-${seconds}`)
  await turn(`back after ${seconds}`); await idle()
  if (seconds !== 5 && seconds !== 600) return `ran with ${seconds} s`
})
if (isPhone) await it('restart of the phone during a turn', async () => {
  await send('[[slow]] once more'); await sleep(3000); await phone.restart(); await shot(p, 'restarting')
  await sleep(8000); await until('the answer ends', async () => !await button('Stop').isVisible(), 120000); await shot(p, 'restarted'); await turn('still there'); await idle(); await shot(p, 'still-there')
})
await it('agents: create, use, rename, delete', async () => {
  await area('Agents'); await button('Create agent').click(); await sleep(1000)
  await p.getByPlaceholder('inbox-triage').fill('travel-help'); await p.getByPlaceholder('Inbox Triage').fill('Travel Help'); await p.getByPlaceholder('What should this agent help with?').fill('Plans trips')
  await dialog.getByRole('button', { name: 'Create agent' }).click(); await seen(/Your agents \| 3/, 30000); await shot(p, 'agent-created')
  await chatWith('Travel Help'); await turn('hello traveller'); await idle(); await shot(p, 'agent-chat')
  await about('Travel Help', 'Name & color'); await button('Rename').click(); await sleep(600); await p.locator('input:visible').last().fill('trips'); await p.keyboard.press('Enter'); await sleep(2000); await shot(p, 'agent-rename')
  if (isPhone) check((await text()).includes('Rename it in FlutterClaw'), 'a new id was not refused in our words')
  await about('Travel Help', 'Name & color'); await clear(); await button('Agent actions').click(); await sleep(800); await shot(p, 'agent-menu')
  await p.getByRole('menuitem', { name: /delete/i }).click(); await sleep(800); await shot(p, 'agent-delete')
  await p.locator('input:visible').last().fill('travel-help', { timeout: 1500 }).catch(() => {})
  await dialog.getByRole('button', { name: /delete/i }).last().click(); await sleep(3000); await area('Agents'); await seen(/Your agents \| 2/); await shot(p, 'agent-deleted')
})
await it('pages about an agent', async () => {
  const bad: string[] = []
  for (const section of ['Instructions', 'Conversation style', 'Voice', 'AI model', 'Memory', 'AI providers & keys', 'Connected apps', 'Skills', 'Actions', 'Plugins', 'Website logins', 'This computer', 'Chat apps', 'Ask before acting', 'Workspace', 'Runtime & limits']) {
    await about(agent, section); await sleep(1000); await shot(p, `about-${section.replace(/\W+/g, '')}`)
    for (const words of await complaints()) bad.push(`${section}: ${words}`)
  }
  check(!bad.length, bad.join('\n'))
})
await it('skills, tools', async () => {
  await about(agent, 'Skills'); await p.getByRole('switch').first().click(); await sleep(1500); await shot(p, 'skill-off'); await about(agent, 'Skills'); await seen(/Off \|/)
  await about(agent, 'Actions'); await p.getByRole('switch').nth(1).click(); await sleep(1500); await shot(p, 'tool-off'); check(!(await complaints()).length, (await complaints()).join())
})
await it('routines', async () => { await area('Routines'); await shot(p, 'routines'); return 'only opened' })
await it('library, inbox', async () => { for (const name of ['Library', 'Inbox', 'Notifications']) { await area(name); await sleep(1000); await shot(p, name.toLowerCase()); check(!(await complaints()).length, (await complaints()).join()) } })
await app.end(); await endBrowser(); await phone.stop()
finish()
