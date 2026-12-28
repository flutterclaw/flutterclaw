// Hermes Desktop, the real build, driven by what a person sees and clicks. Look
// at the pictures it leaves in $OUT/shots.
import { existsSync, mkdirSync, writeFileSync } from 'node:fs'
import { Client } from './gateway.mts'
import { OUT, check, finish, gateway, scenario, sleep, until } from './lab.mts'
import { browse, desktop, endBrowser, shot } from './browser.mts'
import { drive } from './drive.mts'

const phone = await gateway(), isPhone = process.env.TARGET !== 'hermes'
const it = (feature: string, body: () => Promise<string | void>) => scenario('Hermes Desktop', feature, async () => {
  try { return await body() } catch (e: any) {
    await shot(p, 'failed').catch(() => {}); await clear().catch(() => {}); await button('Stop').click({ timeout: 500 }).catch(() => {})
    throw new Error(e.message.split('\n').slice(0, 3).join(' '))
  }
})
const files = () => { phone.file('victim/f', 'x'); phone.file('victim2/f', 'x'); phone.file('readme.txt', 'Read me.\n') }
const agent = isPhone ? 'FlutterClaw' : 'My phone'
files()
const app = await desktop('desktop'), p = app.page

const { text, dialog, seen, label, button, clear, area, chatWith, about, composer, send, turn, idle, complaints, calm, drop, machine, saved } = drive(p)

if (isPhone) await it('sign in with the browser and the number on the phone', async () => {
  await machine('My phone', phone.base); await button('Sign in').click(); await button(/Sign in with FlutterClaw/).click(); await shot(p, 'sign-in')
  const from = phone.lines.length, page = await browse(await until('the page opens', () => app.links()[0]))
  const shown = (await page.locator('.code').innerText()).trim(); await shot(page, 'number')
  await phone.next('sign_in', from).catch(() => {}); await phone.say(`sign-in ${shown}`, 'signed_in')
  await sleep(1500); await shot(page, 'number-done'); await saved('My phone'); await shot(p, 'machine')
})
if (!isPhone) await it('sign in with an access key', async () => {
  await machine('My phone', phone.base); await button('Session token').click(); await p.locator('input[type=password]:visible').last().fill(phone.key); await saved('My phone')
})
await it('list, new chat, streaming', async () => {
  await chatWith(agent); await turn('hello there'); await idle()
  await send('[[slow]] first'); await seen(/word5 /); await shot(p, 'streaming'); await seen(/word200/, 60000); await idle()
  await shot(p, 'chat')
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
  await label('Always allow…').last().click(); await sleep(800); await shot(p, 'always'); await p.getByRole('menuitem').filter({ hasText: /always/i }).last().click(); await sleep(800)
  await p.locator('[role=alertdialog]:visible, [role=dialog]:visible').getByRole('button', { name: /allow/i }).last().click({ timeout: 1500 }).catch(() => {})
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
  await send('[[slowtool]] wait again'); await until('it works', () => button('Stop').isVisible()); await sleep(2500)
  await composer.click(); await p.keyboard.type('look left too'); await button('Steer the current run').click(); await sleep(1500); await shot(p, 'steered')
  // The model answers the note or the tool, whichever it is given last.
  const since = async () => (await text()).split('wait again').pop()!, answer = /Done\.|Mock reply/
  await until('the end', async () => answer.test(await since()) && !await button('Stop').isVisible(), 60000); await sleep(2500); await shot(p, 'after-steer')
  check((await since()).split(answer)[0].split('look left too').length === 2, 'the note is there twice, or not at all')
})
await it('a waiting message goes next', async () => {
  await send('[[slowtool]] hold on'); await until('it works', () => button('Stop').isVisible()); await sleep(2500)
  await send('this one waits'); await sleep(800); await send('this one goes first'); await sleep(1200); await shot(p, 'two-queued')
  await button(/^2 Queued$/).click(); await button('Next').click({ force: true }); await seen(/Mock reply to: [^|]*this one goes first[^]*Mock reply to: [^|]*this one waits/, 60000); await idle(); await shot(p, 'went-next')
})
await it('change a message, branch', async () => {
  await turn('before it'); await idle(); await button('Edit message').click({ force: true }); await sleep(800)
  await p.keyboard.press('Control+A'); await p.keyboard.type('after it'); await p.keyboard.press('Enter'); await seen(/Mock reply to: after it/); await idle(); await shot(p, 'edited')
  check(!(await text()).includes('Mock reply to: before it'), 'the old answer is still there')
  await button('Branch in new chat').click({ force: true }); await seen(/Branched from/); await sleep(1000)
  // Desktop goes on loading a branch of a chat with tools until it is opened again, with a real Hermes as well.
  await label(agent).first().click(); await sleep(2000); await label(isPhone ? 'Bot Chat (2)' : 'Bot Chat #2').first().click(); await sleep(2000)
  await turn('in the branch'); await idle(); await shot(p, 'branch')
})
await it('pictures and files to the agent', async () => {
  mkdirSync(`${OUT}/send`, { recursive: true })
  writeFileSync(`${OUT}/send/dot.png`, Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAoAAAAKCAIAAAACUFjqAAAAEklEQVR4nGP8z4APMOGVHbHSAEEsAROxCnMTAAAAAElFTkSuQmCC', 'base64')); writeFileSync(`${OUT}/send/note.txt`, 'A note from the computer.\n')
  await drop(`${OUT}/send/dot.png`, `${OUT}/send/note.txt`); await sleep(2500); await shot(p, 'attached')
  await turn('look at these', 'note.txt'); await idle(); await shot(p, 'sent-files')
  await calm()
})
await it('pictures and files from the agent', async () => {
  await turn('[[picture]] paint', 'Here it is.'); await idle(); await sleep(1500); await shot(p, 'picture-back')
  await turn('[[file]] write', 'The table.'); await idle(); await sleep(1500); await shot(p, 'file-back')
})
await it('slash commands', async () => {
  await composer.click(); await p.keyboard.type('/'); await sleep(1200); await shot(p, 'commands'); await p.keyboard.press('Backspace')
  for (const line of ['/status', '/usage', '/title A new name', '/reasoning high', '/skills', '/help', '/undo', '/compress', '/btw what is this', '/background [[tool]] go']) {
    await composer.click(); await p.keyboard.insertText(line); await sleep(400); // In one piece: a list of commands that opens late takes the first letters.
    await p.keyboard.press('Escape'); await p.keyboard.press('Enter'); await sleep(2500); await shot(p, `command-${line.slice(1).split(' ')[0]}`); await p.keyboard.press('Escape')
    await composer.click(); await p.keyboard.press('Control+A'); await p.keyboard.press('Backspace')
  }
  check(!(await text()).includes('Mock reply to: /'), 'a command went to the model'); await seen(/A new name/); await calm()
})
await it('model', async () => {
  await label('Mock 1').last().click(); await sleep(1500); await shot(p, 'models'); await label('Mock 2 Reasoning').last().click(); await sleep(1500); await p.keyboard.press('Escape')
  await turn('with the other model'); await idle(); await shot(p, 'other-model'); check((await text()).includes('Mock 2 Reasoning'), 'the model did not change')
})
await it('a second client in the same chat', async () => {
  await turn('the newest chat is this one'); await idle()
  const other = await new Client(phone.base, { token: phone.key }).open(), list = await other.request('session.list', { limit: 20, include_hidden: true })
  const id = (list.sessions.find((s: any) => s.title === 'A new name') ?? list.sessions[0]).id; await other.request('session.resume', { session_id: id })
  await turn('said on the computer'); await idle(); await other.event(id, 'message.complete')
  await other.turn(id, 'said elsewhere'); await seen(/Mock reply to: said elsewhere/); await shot(p, 'two-clients'); other.close()
})
for (const [name, seconds] of [['5 s', 5], ['10 minutes', Number(process.env.LONG_CUT ?? 600)]] as const) await it(`network gone for ${name}`, async () => {
  await send(`[[slow]] ${seconds}`); await sleep(2500); phone.cut(); await sleep(seconds * 1000); await shot(p, `cut-${seconds}`); phone.heal()
  await until('the end of the answer', async () => new RegExp(`\\]\\] ${seconds} \\|[^]*word200`).test(await text()) && !await button('Stop').isVisible(), 120000); await shot(p, `healed-${seconds}`)
  await turn(`back after ${seconds}`); await idle()
  if (seconds !== 5 && seconds !== 600) return `ran with ${seconds} s`
})
if (isPhone) await it('restart of the phone during a turn', async () => {
  await send('[[slow]] once more'); await sleep(3000); await phone.restart(); await shot(p, 'restarting')
  await until('the answer ends', async () => /once more[^]*word200/.test(await text()) && !await button('Stop').isVisible(), 120000); await shot(p, 'restarted'); await turn('still there'); await idle(); await shot(p, 'still-there')
})
await it('agents: create, use, rename, delete', async () => {
  await area('Agents'); await button('Create agent').click(); await sleep(1000)
  await p.getByPlaceholder('inbox-triage').fill('travel-help'); await p.getByPlaceholder('Inbox Triage').fill('Travel Help'); await p.getByPlaceholder('What should this agent help with?').fill('Plans trips')
  await dialog.getByRole('combobox').first().click(); await p.getByRole('option', { name: /My phone/ }).click()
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
  for (const section of ['Instructions', 'Conversation style', 'Voice', 'AI model', 'Memory', 'AI providers & keys', 'Connected apps', 'Skills', 'Actions', 'Plugins', 'Website logins', 'Chat apps', 'Ask before acting', 'Workspace', 'Runtime & limits']) {
    await about(agent, section); await sleep(1000); await shot(p, `about-${section.replace(/\W+/g, '')}`)
    for (const words of await complaints()) bad.push(`${section}: ${words}`)
  }
  check(!bad.length, bad.join('\n'))
})
await it('skills, tools', async () => {
  await about(agent, 'Skills'); await p.getByRole('switch').first().click(); await sleep(1500); await shot(p, 'skill-off'); await about(agent, 'Skills'); await seen(/Off \|/)
  await about(agent, 'Actions'); await p.getByRole('switch').nth(1).click(); await sleep(1500); await shot(p, 'tool-off'); await calm()
})
await it('routines', async () => {
  // The page shows the routines of the machine whose agent was opened last.
  await about(agent, 'Routines'); await area('Routines'); await seen(/No routines yet/); await button('New routine').click(); await sleep(1500)
  await dialog.getByText('Create your own routine').click(); await dialog.getByPlaceholder('Morning brief').fill('Look around'); await dialog.locator('textarea').fill('Look around, please')
  await dialog.getByRole('combobox', { name: 'Frequency' }).click(); await p.getByRole('option', { name: 'Every day' }).click(); await sleep(500); await shot(p, 'routine-form')
  await button('Create routine').click(); await seen(/Not run yet/); await button('Run now').click(); await seen(/SUCCEEDED/, 30000); await shot(p, 'routine-ran')
  if (isPhone) { const jobs = await (await fetch(`${phone.base}/api/cron/jobs`, { headers: { 'x-hermes-session-token': phone.key } })).json(); check(jobs[0]?.name === 'Look around', 'the phone does not have it') }
  await calm()
})
await it('library, inbox', async () => { for (const name of ['Library', 'Inbox', 'Notifications']) { await area(name); await sleep(1000); await shot(p, name.toLowerCase()); await calm() } })
await app.end()
if (isPhone) await scenario('Hermes Desktop', 'sign in with an access key', async () => {
  const second = await desktop('second'), other = drive(second.page)
  try {
    await other.machine('By key', phone.base); await other.button('Session token').click(); await second.page.locator('input[type=password]:visible').last().fill(phone.key); await other.saved('By key')
    await other.chatWith(agent); await other.turn('hello with a key'); await shot(second.page, 'by-key')
  } finally { await shot(second.page, 'by-key-end').catch(() => {}); await second.end() }
})
await endBrowser(); await phone.stop()
finish()
