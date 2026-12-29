// Drives a real Chromium for the tests: one JSON object per line in, one out.
// {id, op, page, ...} is answered by {id, result} or {id, error}; {event} lines
// come in between.
const { chromium } = require('playwright');
const readline = require('readline');

const pages = new Map();
let browser;
// What pages opened with `shared` have in common, as those of a phone do.
let common;
let asks = 0;
const answers = new Map();
const say = (message) => process.stdout.write(JSON.stringify(message) + '\n');

// `isolated` runs scripts out of reach of the page, as iOS does. Without it they
// share everything with the page, as in a WebView of Android.
async function open({ page: id, isolated, origin, checks, shared }) {
  const context = (shared && common) || await browser.newContext({
    viewport: { width: 412, height: 800 }, hasTouch: true, isMobile: true, deviceScaleFactor: 1,
    serviceWorkers: 'block',
  });
  if (shared) common = context;
  const page = await context.newPage();
  const cdp = await context.newCDPSession(page);
  await cdp.send('Page.enable');
  await cdp.send('Accessibility.enable');
  const held = { context, page, cdp, isolated, shared, loading: 0, blocked: {} };
  pages.set(id, held);
  const event = (kind, text, address) => say({ event: 'news', page: id, kind, text, address });
  // Every address goes to the test server; the test decides what is allowed.
  await (shared ? page : context).route('**/*', async (route) => {
    const request = route.request();
    if (checks) {
      const ask = ++asks;
      const isAllowed = await new Promise((done) => {
        answers.set(ask, done);
        say({ event: 'allows', page: id, ask, address: request.url() });
      });
      if (!isAllowed) return route.abort('blockedbyclient');
    }
    if (held.blocked[request.resourceType()]) return route.abort('blockedbyclient');
    const url = new URL(request.url());
    held.loading++;
    try {
      const response = await fetch(origin + url.pathname + url.search, {
        method: request.method(),
        headers: {
          ...request.headers(), 'x-host': url.host,
          // Playwright leaves these out.
          cookie: (await context.cookies(url.href)).map((it) => `${it.name}=${it.value}`).join('; '),
        },
        body: request.postDataBuffer() || undefined,
        redirect: 'manual',
      });
      await route.fulfill({
        status: response.status,
        headers: {
          ...Object.fromEntries(response.headers),
          'set-cookie': response.headers.getSetCookie().join('\n'),
        },
        body: Buffer.from(await response.arrayBuffer()),
      });
    } catch (_) {
      await route.abort().catch(() => {});
    } finally {
      held.loading--;
    }
  });
  page.on('framenavigated', (frame) => {
    if (frame === page.mainFrame()) say({ event: 'at', page: id, address: frame.url() });
  });
  page.on('dialog', async (dialog) => {
    if (dialog.type() === 'prompt') {
      const ask = ++asks;
      const answer = await new Promise((done) => {
        answers.set(ask, done);
        say({ event: 'asks', page: id, ask, text: dialog.message() });
      });
      return (answer === null ? dialog.dismiss() : dialog.accept(answer)).catch(() => {});
    }
    event('dialog', dialog.message());
    dialog.dismiss().catch(() => {});
  });
  context.on('page', (other) => {
    if (shared || other === page) return;
    held.loading++;
    other.waitForLoadState('commit').catch(() => {}).then(() => {
      event('window', '', other.url());
      held.loading--;
      return other.close();
    }).catch(() => {});
  });
  page.on('download', (download) => {
    event('download', download.suggestedFilename(), download.url());
    download.cancel().catch(() => {});
  });
}

async function run({ page: id, body, args, inPage }) {
  const { cdp, isolated, page } = pages.get(id);
  await page.waitForLoadState('domcontentloaded').catch(() => {});
  const { frameTree } = await cdp.send('Page.getFrameTree');
  let target;
  if (isolated && !inPage) {
    const world = await cdp.send('Page.createIsolatedWorld', { frameId: frameTree.frame.id, worldName: 'fc' });
    target = { executionContextId: world.executionContextId };
  } else {
    const { result } = await cdp.send('Runtime.evaluate', { expression: 'globalThis' });
    target = { objectId: result.objectId };
  }
  const { result, exceptionDetails } = await cdp.send('Runtime.callFunctionOn', {
    ...target,
    functionDeclaration: `async function(${Object.keys(args).join(',')}) {${body}}`,
    arguments: Object.values(args).map((value) => ({ value })),
    awaitPromise: true, returnByValue: true, userGesture: true,
  });
  if (exceptionDetails) {
    throw new Error(exceptionDetails.exception?.description || exceptionDetails.text);
  }
  return result.value ?? null;
}

const operations = {
  open,
  run,
  async go({ page: id, address, timeout }) {
    const { page } = pages.get(id);
    try {
      await page.goto(address, { timeout, waitUntil: 'load' });
    } catch (error) {
      if (!/Download is starting|interrupted/.test(error.message)) throw error;
    }
  },
  async back({ page: id }) {
    const { page, cdp } = pages.get(id);
    const { currentIndex } = await cdp.send('Page.getNavigationHistory');
    if (currentIndex < 2) return false;
    await page.goBack({ waitUntil: 'load' });
    return true;
  },
  async forward({ page: id }) {
    const { page, cdp } = pages.get(id);
    const { currentIndex, entries } = await cdp.send('Page.getNavigationHistory');
    if (currentIndex + 1 >= entries.length) return false;
    await page.goForward({ waitUntil: 'load' });
    return true;
  },
  async dress({ page: id, agent, width, height, blocked }) {
    const { page, cdp } = pages.get(id);
    await page.goto('about:blank');
    await cdp.send('Emulation.setUserAgentOverride', { userAgent: agent });
    await page.setViewportSize({ width, height });
    const types = { images: 'image', fonts: 'font', styles: 'stylesheet', media: 'media', scripts: 'script' };
    pages.get(id).blocked = Object.fromEntries(blocked.map((name) => [types[name], true]));
  },
  async startWith({ page: id, scripts }) {
    const held = pages.get(id);
    for (const identifier of held.started || []) {
      await held.cdp.send('Page.removeScriptToEvaluateOnNewDocument', { identifier });
    }
    held.started = [];
    for (const source of scripts) {
      const { identifier } = await held.cdp.send('Page.addScriptToEvaluateOnNewDocument', { source });
      held.started.push(identifier);
    }
  },
  async cookies({ page: id }) {
    const { page, context } = pages.get(id);
    return context.cookies(page.url());
  },
  async setCookie({ page: id, ...cookie }) {
    await pages.get(id).context.addCookies([cookie]);
  },
  async deleteCookie({ page: id, name }) {
    await pages.get(id).context.clearCookies({ name });
  },
  async tap({ page: id, x, y }) {
    await pages.get(id).page.touchscreen.tap(x, y);
  },
  async settled({ page: id }) {
    const held = pages.get(id);
    for (let round = 0; round < 20; round++) {
      await held.page.waitForTimeout(30);
      await held.page.waitForLoadState('load').catch(() => {});
      // A new page ends this as well, and needs a look of its own.
      const isQuiet = await held.page.evaluate(() => new Promise((done) => {
        let timer = setTimeout(done, 60, true);
        const limit = setTimeout(done, 1500, true);
        new MutationObserver(() => {
          clearTimeout(timer);
          timer = setTimeout(() => { clearTimeout(limit); done(true); }, 60);
        }).observe(document, { subtree: true, childList: true, attributes: true, characterData: true });
      })).catch(() => false);
      if (isQuiet && !held.loading) return;
    }
  },
  async state({ page: id }) {
    const { page } = pages.get(id);
    return { address: page.url(), title: await page.title() };
  },
  // For what a test itself wants to know of the page.
  async evaluate({ page: id, script }) {
    return (await pages.get(id).page.evaluate(script)) ?? null;
  },
  // What Chromium computes for assistive technology.
  async accessibility({ page: id }) {
    const { cdp } = pages.get(id);
    const { nodes } = await cdp.send('Accessibility.getFullAXTree');
    return nodes.filter((node) => !node.ignored).map((node) => ({
      role: node.role?.value ?? '', name: node.name?.value ?? '',
    }));
  },
  async picture({ page: id, whole, path, clip }) {
    await pages.get(id).page.screenshot({ path, fullPage: whole, type: 'png', clip });
  },
  async close({ page: id }) {
    const held = pages.get(id);
    await (held?.shared ? held.page : held?.context)?.close();
    pages.delete(id);
  },
  async cookiesOf({ address }) {
    return common ? common.cookies(address) : [];
  },
  async putCookie({ cookie }) {
    await common.addCookies([cookie]);
  },
  async dropCookie({ name, domain, path }) {
    await common.clearCookies({ name, domain, path });
  },
  // As after the app was installed again.
  async loseAll() {
    await common?.close();
    common = undefined;
  },
};

(async () => {
  browser = await chromium.launch();
  say({ event: 'ready' });
  readline.createInterface({ input: process.stdin }).on('line', async (line) => {
    const { id, op, ...rest } = JSON.parse(line);
    if (op === 'answer') {
      answers.get(rest.ask)?.(rest.value);
      answers.delete(rest.ask);
      return;
    }
    try {
      say({ id, result: (await operations[op](rest)) ?? null });
    } catch (error) {
      say({ id, error: String(error.message).split('\n')[0] });
    }
  }).on('close', async () => {
    await browser.close();
    process.exit(0);
  });
})();
