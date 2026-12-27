// Runs steps in a real Chromium: a JSON list of {show, run, evaluate, scripts}
// on the standard input, a JSON list of results on the standard output.
const { chromium } = require('playwright');
const { readFileSync } = require('fs');

(async () => {
  const { guard, steps } = JSON.parse(readFileSync(0, 'utf8'));
  const browser = await chromium.launch();
  const context = await browser.newContext({
    viewport: { width: 412, height: 800 }, hasTouch: true, isMobile: true,
    permissions: ['geolocation', 'clipboard-read'], geolocation: { latitude: 1, longitude: 2 },
  });
  await context.addInitScript(guard);
  await context.route('**/*', (route) => route.fulfill({
    contentType: 'text/html',
    body: route.request().url().includes('frame') ? '<button onclick="document.title=\'in\'">In</button>' : '<p>Page</p>',
  }));
  const page = await context.newPage();
  await page.goto('https://site.example/');
  const results = [];
  for (const step of steps) {
    if (step.show !== undefined) {
      await page.goto('https://site.example/');
      await page.evaluate((html) => { document.body.innerHTML = html; }, step.show);
      await page.waitForTimeout(step.pause || 0);
    }
    try {
      if (step.evaluate) results.push(await page.evaluate(step.evaluate));
      else if (step.run) results.push(await page.evaluate(`(async (${Object.keys(step.args || {})}) => {${step.run}})(${Object.values(step.args || {}).map((v) => JSON.stringify(v))})`));
    } catch (error) {
      results.push('error: ' + error.message);
    }
  }
  console.log(JSON.stringify(results.map((r) => (r === undefined ? null : r))));
  await browser.close();
})();
