// Hands and eyes for the window of Hermes Desktop, which is also the page of
// the web app: what a person sees, clicks and types.
import type { Page } from '@playwright/test'
import { check, sleep, until } from './lab.mts'

export function drive(p: Page) {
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
  async function area(name: string) { await clear(); await p.getByText(name, { exact: true }).first().click(); await sleep(1500)
    // A click on the page that is open hides the list of chats.
    if (name === 'Chats' && !(await text()).includes('New chat')) { await p.getByText(name, { exact: true }).first().click(); await sleep(1500) }
  }
  // An agent without a name of its own has that of its machine, which is above it and folds the list.
  let added = ''
  const card = (name: string) => label(name).nth(name === added ? 1 : 0)
  async function chatWith(name: string) { await area('Chats'); await card(name).click(); await sleep(2500) }
  /** One of the pages about an agent. */
  async function about(name: string, section: string) {
    await area('Agents'); await label(name).last().click(); await sleep(1500)
    await until(section, async () => {
      if (await button('Open agent').isVisible()) await button('Open agent').click().catch(() => {})
      return button(new RegExp(`^${section}`)).isVisible()
    })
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
    added = name
    await until('the machines', async () => {
      await p.getByText('Settings', { exact: true }).first().click({ timeout: 2000 }).catch(() => {})
      return p.getByText('Machines', { exact: true }).first().click({ timeout: 2000 }).then(() => true, () => false)
    }, 120000)
    await p.getByText('Add machine', { exact: true }).click(); await p.getByText('Remote machine', { exact: true }).last().click()
    await p.getByPlaceholder('Homelab', { exact: true }).fill(name); await p.getByLabel('Machine URL').fill(address); await p.keyboard.press('Tab'); await sleep(2500)
  }
  const saved = async (name: string) => { await button('Save connection').click(); await seen(new RegExp(`${name} \\|[^|]*(v2\\.0\\.0|vgit\\.\\w+)[^|]*\\| Connected`), 30000) }
  /** What is asked for is on the screen, and the app complains about nothing. */
  const calm = async () => { const bad = await complaints(); check(!bad.length, bad.join('; ')) }
  return { text, dialog, seen, label, button, clear, area, card, chatWith, about, composer, send, turn, idle, complaints, calm, drop, machine, saved }
}
