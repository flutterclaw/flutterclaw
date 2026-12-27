// Hermes Desktop on a screen of its own, and the browser its sign-in opens.
import { chmodSync, existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import { createRequire } from 'node:module'
import type { Browser, Page } from '@playwright/test'
import { HERMES, OUT, VENV, hermesHome, listening, sleep, start, stop, until } from './lab.mts'

const app = `${HERMES}/apps/desktop`
const { chromium } = createRequire(`${app}/package.json`)('@playwright/test') as typeof import('@playwright/test')

let shots = 0
export async function shot(page: Page, name: string) {
  mkdirSync(`${OUT}/shots`, { recursive: true })
  await page.screenshot({ path: `${OUT}/shots/${String(++shots).padStart(2, '0')}-${name}.png` })
}

let display: ReturnType<typeof start> | null = null
/** The real build of Hermes Desktop. [remote] is the address and the key of a gateway; without it the app starts as new. */
export async function desktop(name: string, remote?: { url: string; key: string }) {
  if (!display) { display = start(['Xvfb', ':77', '-screen', '0', '1400x900x24'], { log: 'xvfb.log' }); await until('the screen', () => existsSync('/tmp/.X11-unix/X77')) }
  const home = hermesHome(name), user = `${OUT}/homes/${name}-user`, links = `${OUT}/homes/${name}/links`
  // The app hands the page to sign in to `xdg-open`; this one only writes it down.
  mkdirSync(`${home.HOME}/bin`, { recursive: true }); writeFileSync(`${home.HOME}/bin/xdg-open`, `#!/bin/sh\necho "$1" >> '${links}'\n`); chmodSync(`${home.HOME}/bin/xdg-open`, 0o755)
  const child = start([`${app}/node_modules/electron/dist/electron`, '--no-sandbox', '--remote-debugging-port=9333', '.'], { cwd: app, log: `${name}.log`, env: {
    ...home, PATH: `${home.HOME}/bin:${process.env.PATH}`, DISPLAY: ':77', XDG_CONFIG_HOME: `${home.HOME}/xdg`, HERMES_DESKTOP_USER_DATA_DIR: user, HERMES_DESKTOP_HERMES_ROOT: HERMES, HERMES_DESKTOP_PYTHON: `${VENV}/bin/python`,
    HERMES_DESKTOP_CDP_PORT: '9333', HERMES_DESKTOP_DISABLE_GPU: '1', HERMES_DESKTOP_SKIP_QUIT_CONFIRM: '1', HERMES_DESKTOP_SKIP_PROTOCOL_REGISTRATION: '1', HERMES_DESKTOP_PASSWORD_STORE: 'basic',
    ...(remote ? { HERMES_DESKTOP_REMOTE_URL: remote.url, HERMES_DESKTOP_REMOTE_TOKEN: remote.key } : {}) } })
  await listening(9333, 60000)
  const link = await chromium.connectOverCDP('http://127.0.0.1:9333')
  const page = await until('the window', () => link.contexts()[0]?.pages().find(p => p.url().includes('index.html')), 60000)
  page.setDefaultTimeout(8000)
  return {
    page, child,
    links: () => existsSync(links) ? readFileSync(links, 'utf8').split('\n').filter(Boolean) : [],
    async end() {
      await link.close().catch(() => {}); await stop(child)
      // It starts a gateway of its own, which outlives the window.
      const pid = existsSync(`${home.HERMES_HOME}/gateway.pid`) ? JSON.parse(readFileSync(`${home.HERMES_HOME}/gateway.pid`, 'utf8')) : null
      try { if (pid) process.kill(typeof pid === 'object' ? pid.pid : pid) } catch { /* gone */ }
      await sleep(500)
    },
  }
}

let web: Browser | null = null
/** A page in an ordinary browser. */
export async function browse(url: string): Promise<Page> {
  web ??= await chromium.launch({ executablePath: '/usr/bin/google-chrome', args: ['--no-sandbox', '--no-proxy-server'] })
  const page = await (await web.newContext({ viewport: { width: 1400, height: 900 } })).newPage()
  page.setDefaultTimeout(8000); await page.goto(url)
  return page
}
export async function endBrowser() { await web?.close(); web = null }
