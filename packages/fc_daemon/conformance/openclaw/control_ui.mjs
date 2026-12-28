// The Control UI in front of the phone.
import { Page } from './browser.mjs';
import { check, scenario, serveControlUi, sleep, until } from './lab.mjs';
import { clearStage, setStage } from './stage.mjs';

let phone;
let recorder;
let model;
let site;
let ui;

const picture =
  'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAIAAACQkWg2AAAAF0lEQVR42mP8z8BQz0AEYBxVSF+FABJADveWkH6oAAAAAElFTkSuQmCC';
const calls = (method) => recorder.calls().filter((call) => call.method === method);
const card = () => ui.page.locator('.chat-inline-approval').first();
const button = (name) => ui.page.getByRole('button', { name }).first();

/** What the page says in the chat, without the lists around it. */
const chat = async () =>
  (await ui.page.locator('.chat-thread, .chat-pane').first().innerText()).replace(/\s+/g, ' ');
const count = async (words) => (await chat()).split(words).length - 1;

/** The agent asks for a permission, which is answered on the page. */
async function permission(what, answer) {
  await ui.send(`${what} [[tool terminal {"command":"rm -r ${what}"}]]`);
  await card().waitFor({ timeout: 20_000 });
  await ui.shot(`permission-${what}`);
  await card().getByRole('button', { name: answer }).first().click();
  await card().waitFor({ state: 'detached', timeout: 20_000 });
}
const pending = () => phone.say('status', 'status');

/** Every page of the menu that has something to do with the phone. */
const pages = {
  '/sessions': /Sessions/,
  '/automations': /Automations/,
  '/usage': /Usage/,
  '/skills': /Skills/,
  '/settings/agents': /FlutterClaw|default/,
  '/settings/channels': /Channels/,
  '/settings/devices': /Devices/,
  '/settings/approvals': /Approvals/,
  '/settings/connection': /Gateway/,
  '/settings/general': /Settings/,
  '/settings/model-providers': /Model/,
  '/settings/about': /Version|About/,
  '/activity': /Activity/,
  '/logs': /Logs/,
};

await scenario(
  'Control UI',
  {
    async 'an address that is not allowed'() {
      const stranger = await serveControlUi();
      const other = await Page.open(stranger.origin, 'stranger');
      await other.signIn(recorder.url, phone.token);
      await other.waitFor('Couldn’t connect');
      await other.shot('refused');
      const text = await other.text();
      await other.close();
      stranger.close();
      return text.slice(0, 300);
    },
    async 'pairing by request'() {
      await ui.signIn(recorder.url, phone.token);
      await ui.waitFor('Approve this browser');
      await ui.shot('pairing');
      const text = await ui.text();
      await phone.pair();
      await ui.composer.waitFor({ timeout: 40_000 });
      await ui.waitFor('No messages yet');
      return text.slice(0, 300);
    },
    async 'reply, streamed'() {
      await ui.send('hello');
      await ui.waitFor('Mock reply to: hello');
      const parts = recorder.frames.filter(
        ({ frame }) => frame?.event === 'chat' && frame.payload.state === 'delta',
      );
      check(parts.length > 1, `${parts.length} parts`);
      check((await count('Mock reply to: hello')) === 1, await chat());
    },
    async 'markdown and thinking'() {
      await ui.send('[[markdown]]');
      await ui.waitFor("void main() => print('hi');");
      await ui.send('[[reason]]');
      await ui.waitFor('The answer is 42.');
      await ui.waitFor('First I weigh the options.');
      await ui.shot('markdown');
    },
    async 'text that repeats what was shown'() {
      await ui.send('[[twice The sky is blue.]]');
      await ui.waitFor('And more.');
      await sleep(2000);
      await ui.shot('twice');
      const text = await chat();
      const shown = text.split('The sky is blue.').length - 1;
      check(shown === 3 && text.split('And more.').length === 2, `${shown} times: ${text}`);
    },
    async 'permission: once'() {
      await permission('one', /Allow once/i);
      await ui.waitFor('Tool said:');
    },
    async 'permission: denied'() {
      await permission('two', /Deny/i);
      await until('two answers', async () => (await count('Tool said:')) >= 2);
    },
    async 'permission: always'() {
      await permission('three', /Always/i);
      await until('three answers', async () => (await count('Tool said:')) >= 3);
      await ui.send('three again [[tool terminal {"command":"rm -r three"}]]');
      await until('four answers', async () => (await count('Tool said:')) >= 4);
      await pending();
    },
    async 'question of the agent'() {
      const call = { questions: [{ question: 'Tea or coffee?', choices: ['Tea', 'Coffee'] }] };
      await ui.send(`[[tool clarify ${JSON.stringify(call)}]]`);
      await sleep(2500);
      await ui.shot('question');
      await ui.page.getByText('Coffee', { exact: true }).last().click();
      await sleep(500);
      const submit = button('Submit');
      if (await submit.count()) await submit.click();
      await ui.waitFor('"user_response":"Coffee"');
    },
    async 'stop'() {
      await ui.send('[[slow]]');
      await ui.waitFor('word8');
      await button(/^Stop/).click();
      await sleep(2500);
      const text = await chat();
      check(!text.includes('word60'), 'It went on.');
      await ui.shot('stopped');
      check(calls('chat.abort').at(-1)?.ok, JSON.stringify(calls('chat.abort').at(-1)));
    },
    async 'picture'() {
      const input = ui.page.locator('input[type=file]').first();
      await input.setInputFiles({
        name: 'square.png',
        mimeType: 'image/png',
        buffer: Buffer.from(picture, 'base64'),
      });
      await sleep(1000);
      await ui.shot('picture-draft');
      await ui.send('how many? [[pictures]]');
      await ui.waitFor(/I see 1 picture/i);
      await ui.shot('picture');
    },
    async 'model of the chat'() {
      await ui.page.getByText('mock-1', { exact: true }).last().click();
      await sleep(1000);
      await ui.shot('models');
      await ui.page.getByText('mock-2').last().click();
      await sleep(700);
      // Asked once a chat is longer.
      const confirm = button('Switch model');
      if (await confirm.count()) await confirm.click();
      await until('the change', () =>
        calls('sessions.patch').some((call) => call.ok && call.params?.model),
      );
      await ui.page.keyboard.press('Escape');
      await ui.send('other model');
      await ui.waitFor('Mock reply to: other model');
      check(model.requests.at(-1).model === 'mock-2', model.requests.at(-1).model);
    },
    async 'history after loading the page again'() {
      await ui.page.reload({ waitUntil: 'load' });
      await ui.waitFor('Mock reply to: other model');
      await sleep(1500);
      await ui.shot('history');
    },
    async 'commands of the phone'() {
      await ui.composer.fill('/und');
      await ui.waitFor('Take back your last message');
      await ui.shot('commands');
      await ui.composer.fill('');
    },
    async 'a second client at the same time'() {
      const other = await Page.open(site.origin, 'second');
      await other.signIn(recorder.url, phone.token);
      await other.waitFor('Approve this browser');
      await phone.pair();
      await other.waitFor('Mock reply to: other model', { timeout: 60_000 });
      await other.send('from the second');
      await ui.waitFor('Mock reply to: from the second');
      check((await count('Mock reply to: from the second')) === 1, await chat());
      await other.close();
    },
    async 'compact'() {
      await ui.send('/compact');
      await until('sessions.compact', () => calls('sessions.compact').at(-1)?.ok);
      await sleep(1500);
      await ui.shot('compact');
      return JSON.stringify(calls('sessions.compact').at(-1).payload).slice(0, 200);
    },
    async 'new chat, and the list'() {
      await ui.page.locator('[aria-label*="New session"]:visible').first().click();
      await sleep(1500);
      await ui.shot('new-chat');
      const box = ui.page.locator('textarea:visible').first();
      await box.fill('a second chat [[context]]');
      await ui.page.keyboard.press('Enter');
      await ui.waitFor('I see 2 messages.', { timeout: 40_000 });
      await sleep(2500);
      await ui.shot('list');
      return ui.page.url().replace(site.origin, '');
    },
    async 'the address of a chat, in another browser'() {
      // It holds the title and a short form of the id, and no key.
      const address = new URL(ui.page.url()).pathname;
      const other = await Page.open(site.origin, 'third');
      await other.signIn(recorder.url, phone.token);
      await other.waitFor('Approve this browser');
      await phone.pair();
      await other.composer.waitFor({ timeout: 40_000 });
      await other.go(address);
      await other.waitFor('a second chat [[context]]');
      await other.shot('address');
      await other.close();
      return address;
    },
    async 'reset'() {
      await ui.send('/reset');
      await ui.waitFor('No messages yet');
      await ui.shot('reset');
      await ui.send('clean [[context]]');
      await ui.waitFor('I see 2 messages.');
    },
    async 'main is the default agent'() {
      await ui.go('/chat?session=agent%3Amain%3Amain');
      await ui.waitFor('Mock reply to: from the second');
    },
    async 'automations'() {
      await ui.go('/automations');
      await ui.page.locator('button:visible, a:visible', { hasText: 'New automation' }).first().click();
      await ui.page.locator('#cron-payload-text').fill('water the plants');
      await button('Create automation').click();
      await until('cron.add', () => calls('cron.add').at(-1)?.ok);
      await sleep(2500);
      await ui.shot('automation');
      await ui.go('/automations');
      await ui.waitFor(/water the plants/i);
      await sleep(1000);
      await ui.shot('automations');
      await ui.page.getByText('water the plants').first().click();
      await sleep(1500);
      await ui.shot('automation-open');
      return JSON.stringify(calls('cron.add').at(-1).params).slice(0, 300);
    },
    async 'pages'() {
      const broken = [];
      for (const [path, words] of Object.entries(pages)) {
        await ui.go(path);
        await sleep(3500);
        const name = path.replace(/\W+/g, '_');
        await ui.shot(`page${name}`);
        const text = await ui.text();
        console.log(`  ${path}: ${text.slice(0, 900)}`);
        if (!words.test(text)) broken.push(`${path}: ${text.slice(0, 200)}`);
        // The phone refuses to say what its agents may do, and why.
        if (/unknown method|missing scope|undefined|NaN|Couldn.t load(?! approvals)/.test(text)) broken.push(`${path}: ${text}`);
      }
      check(!broken.length, broken.join('\n'));
    },
    async 'restart of the phone'() {
      await ui.go('/chat?session=agent%3Adefault%3Amain');
      await ui.waitFor('Mock reply to: from the second');
      await phone.restart(1500);
      await sleep(6000);
      await ui.shot('restart');
      await ui.send('after the restart');
      await ui.waitFor('Mock reply to: after the restart', { timeout: 60_000 });
    },
    async 'the phone is killed while it asks'() {
      // Deleting was always allowed above.
      await ui.send('z [[tool terminal {"command":"chmod 777 killed"}]]');
      await card().waitFor({ timeout: 20_000 });
      await phone.crash(1500);
      await sleep(9000);
      await ui.shot('killed');
      await card().getByRole('button', { name: /Allow once/ }).first().click();
      await ui.waitFor("cannot access 'killed'");
      check((await count("cannot access 'killed'")) === 1, await chat());
    },
    async 'nothing failed in the page'() {
      check(!ui.problems.length, ui.problems.join('\n'));
    },
    async 'what the phone refused'() {
      return recorder.refusals().join(' | ');
    },
  },
  {
    async before(context) {
      site = await serveControlUi();
      await setStage(context, 'control_ui', {
        settings: JSON.stringify({ gateway: { allowed_origins: [site.origin] } }),
      });
      ({ phone, recorder, model } = context);
      ui = await Page.open(site.origin, 'control');
      if (process.argv.length > 2 && !process.argv.includes('pairing')) {
        await ui.signIn(recorder.url, phone.token);
        await ui.waitFor('Approve this browser');
        await phone.pair();
        await ui.composer.waitFor({ timeout: 40_000 });
      }
      let failed = 0;
      context.onFailure = () => ui.shot(`failed-${++failed}`);
    },
    async after(context) {
      await ui?.close();
      site?.close();
      await clearStage(context);
    },
  },
);
