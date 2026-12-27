// The published Control UI in Chromium, as a person would use it.
import fs from 'node:fs';
import { cleanEnvironment, requireBrowser, shots, sleep, until, work } from './lab.mjs';

const { chromium } = requireBrowser('playwright');

export class Page {
  /** Opens `origin` with a profile that is empty, unless `keeps` is true. */
  static async open(origin, name, { keeps = false, path = '/' } = {}) {
    const self = new Page();
    self.origin = origin;
    self.name = name;
    self.problems = [];
    const profile = `${work}/browser/${name}`;
    if (!keeps) fs.rmSync(profile, { recursive: true, force: true });
    self.context = await chromium.launchPersistentContext(profile, {
      headless: true,
      viewport: { width: 1280, height: 860 },
      env: cleanEnvironment(),
      args: ['--no-proxy-server'],
    });
    self.page = self.context.pages()[0] ?? (await self.context.newPage());
    self.page.on('pageerror', (error) => self.problems.push(`${error}`));
    await self.page.goto(origin + path, { waitUntil: 'load' });
    return self;
  }

  async text() {
    return (await this.page.innerText('body')).replace(/\s+/g, ' ');
  }

  async shot(name) {
    await this.page.screenshot({ path: `${shots}/${this.name}-${name}.png` });
  }

  async waitFor(words, { timeout = 30_000, gone = false } = {}) {
    const isThere = async () => {
      const text = await this.text();
      return (words instanceof RegExp ? words.test(text) : text.includes(words)) !== gone;
    };
    try {
      await until(`${gone ? 'no ' : ''}${words} on the page`, isThere, { timeout, every: 250 });
    } catch (error) {
      await this.shot('failure');
      throw new Error(`${error.message}\n${(await this.text()).slice(0, 1200)}`);
    }
  }

  async signIn(url, key) {
    const address = this.page.locator('#login-gate-url');
    const folded = this.page.locator('.login-gate__connection summary').first();
    await address.or(folded).first().waitFor();
    if (!(await address.isVisible())) await folded.click();
    await address.fill(url);
    await this.page.locator('#login-gate-credential').fill(key);
    await this.page.getByRole('button', { name: 'Connect', exact: true }).first().click();
  }

  get composer() {
    return this.page.locator('.agent-chat__composer-combobox textarea:visible').first();
  }

  async send(text) {
    await this.composer.waitFor({ timeout: 30_000 });
    await this.composer.fill(text);
    await this.page.keyboard.press('Enter');
    await sleep(200);
    // The first one only picks the command from the menu.
    if (/^\/\w+$/.test(text)) await this.page.keyboard.press('Enter');
  }

  async go(path) {
    await this.page.goto(this.origin + path, { waitUntil: 'load' });
  }

  async close() {
    await this.context.close();
  }
}
