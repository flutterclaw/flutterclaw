// The web app of Hermes: a gateway on a computer serves it, and the phone is
// added there as another machine.
import { RealHermes, check, finish, gateway, run, scenario, sleep, until } from './lab.mts'
import { browse, endBrowser, shot } from './browser.mts'
import { drive } from './drive.mts'

const phone = await gateway()
phone.file('victim/f', 'x'); phone.file('readme.txt', 'Read me.\n')
const computer = new RealHermes(9121, 8643)
await computer.start()
const said = await run(['hermes', 'webapp', '--no-open', '--skip-build'], { env: computer.env, ms: 90000 }), link = said.text.match(/http:\/\/\S*launch#ticket=\S+/)?.[0]
check(link, `no address of the web app: ${said.text}`)
const p = await browse(link), { seen, button, about, area, send, turn, idle, calm, machine, saved } = drive(p)
const it = (feature: string, body: () => Promise<string | void>) => scenario('Hermes web app', feature, async () => {
  try { return await body() } catch (e: any) { await shot(p, 'web-failed').catch(() => {}); throw new Error(e.message.split('\n').slice(0, 3).join(' ')) }
})

await it('sign in with the browser and the number on the phone', async () => {
  await machine('My phone', phone.base); await button('Sign in').click(); await sleep(500)
  const from = phone.lines.length, opened = p.context().waitForEvent('page', { timeout: 15000 }).catch(() => null)
  await button(/^Sign in with /).click(); const page = await opened; check(page, 'no page opened')
  const shown = (await page.locator('.code').innerText()).trim(); await shot(page, 'web-number')
  await phone.next('sign_in', from); await phone.say(`sign-in ${shown}`, 'signed_in'); await sleep(2000); if (!page.isClosed()) await shot(page, 'web-number-done')
  await saved('My phone'); await shot(p, 'web-machine')
  // The web app looks for the agents of another machine when this page opens.
  await area('Agents'); await seen(/Your agents \| 2/, 30000)
})
await it('new chat, streaming, tool', async () => { 
  // It calls the first agent of a machine by the name of the machine.
  await area('Chats'); await p.locator('.portal-agent-name >> visible=true').first().click(); await sleep(2500)
  ; await turn('hello from the browser'); await idle(); await turn('[[tools2]] read', 'Read me.'); await idle(); await shot(p, 'web-chat') })
await it('tool with approval', async () => { await send('[[danger]] one'); await until('it asks', () => button(/^Run/).isVisible()); await shot(p, 'web-approval'); await button(/^Run/).click(); await idle(); await seen(/no output/) })
await it('stop', async () => { await send('[[slow]] long'); await seen(/word5 /); await button('Stop').click(); await idle(); await shot(p, 'web-stopped') })
await it('pages about an agent', async () => { for (const section of ['Memory', 'Skills', 'Actions', 'AI providers & keys']) { await about('My phone', section); await calm() } await shot(p, 'web-agent') })
await it('routines', async () => { await area('Routines'); await calm(); await shot(p, 'web-routines') })
await endBrowser(); await computer.stop(); await phone.stop(); finish()
