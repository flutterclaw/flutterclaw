// Devices that lend the agent of the phone what they have: the official node
// program on this computer, and an app with a camera.
import { App, readSetupCode } from './app.mjs';
import { check, clientHome, jsonIn, openclaw, scenario, start, until } from './lab.mjs';
import { clearStage, setStage } from './stage.mjs';
import { Tui } from './terminal.mjs';

let phone;
let recorder;
let laptop;
let app;
let camera;
let env;
const setupCode = async () => (await phone.say(`setup-code ${recorder.url}`, 'setup_code')).code;

async function cli(...args) {
  const { code, all, out } = await openclaw(env, args);
  check(code === 0, `openclaw ${args.join(' ')} ended with ${code}: ${all}`);
  return out;
}

/** Lets the agent use its `nodes` tool, and answers its request if it has one. */
async function agent(input, { choice = 'once', words = '' } = {}) {
  const operator = app.connections.at(-1).client;
  const from = phone.events.length;
  const idempotencyKey = crypto.randomUUID();
  const run = operator.request(
    'agent',
    { message: `[[tool nodes ${JSON.stringify(input)}]] ${words}`, idempotencyKey },
    { expectFinal: true, timeoutMs: 90_000 },
  );
  let isOver = false;
  void run.finally(() => (isOver = true)).catch(() => {});
  let asked = false;
  while (!isOver) {
    if (!asked && phone.events.slice(from).some((event) => event.prompt_id)) {
      asked = true;
      await phone.say(`approve ${choice}`, 'approved');
    }
    await new Promise((done) => setTimeout(done, 200));
  }
  const { result } = await run;
  return { text: result.payloads.map((payload) => payload.text).join('\n'), asked };
}

await scenario(
  'Node',
  {
    async 'official node program joins'() {
      laptop = start(
        'openclaw',
        ['node', 'run', '--pair', await setupCode(), '--display-name', 'Laptop'],
        { env: clientHome('node'), stdio: 'ignore' },
      );
      await phone.pair();
      const known = await until(
        'the laptop',
        async () => jsonIn(await cli('nodes', 'status', '--json')).nodes.find((one) => one.connected),
        { timeout: 120_000, every: 1000 },
      );
      check(known.displayName === 'Laptop', JSON.stringify(known));
      check(!known.commands.length, 'It may do things nobody allowed.');
      const { commands } = await phone.say('node', 'node');
      return commands.join();
    },
    async 'command line: describe and invoke'() {
      check((await cli('nodes', 'describe', '--node', 'Laptop')).includes('Laptop'), 'no name');
      const answer = await cli(
        ...['nodes', 'invoke', '--node', 'Laptop', '--command', 'system.which'],
        ...['--params', '{"bins":["sh"]}'],
      );
      check(answer.includes('/sh'), answer);
    },
    async 'app joins with a setup code'() {
      const { bootstrapToken } = readSetupCode(await setupCode());
      app = new App('android', { name: 'Pixel' });
      camera = await app.connect(recorder.url, 'node', { bootstrapToken });
      check(camera.hello, `${camera.error}`);
      const operator = await app.connect(recorder.url, 'operator');
      check(operator.hello, `${operator.error}`);
    },
    async 'agent: status'() {
      const { text, asked } = await agent({ action: 'status' });
      check(text.includes('Pixel') && text.includes('Laptop') && !asked, text);
    },
    async 'agent: a program on the laptop'() {
      const { text } = await agent({ action: 'which', node: 'Laptop', bins: ['sh'] });
      check(text.includes('/sh'), text);
    },
    async 'agent: takes a picture and sees it'() {
      const { text, asked } = await agent(
        { action: 'camera_snap', node: 'Pixel', facing: 'back' },
        { words: '[[pictures]]' },
      );
      check(app.invoked.includes('camera.snap'), text);
      return `${text.slice(0, 200)}${asked ? ' (asked first)' : ''}`;
    },
    async 'agent: calendar and location'() {
      const calendar = await agent({
        ...{ action: 'invoke', node: 'Pixel', invokeCommand: 'calendar.events' },
        invokeParamsJson: '{}',
      });
      check(calendar.text.includes('Standup'), calendar.text);
      const place = await agent({ action: 'location_get', node: 'Pixel' });
      check(place.text.includes('48.2'), place.text);
    },
    async 'agent: the owner says no'() {
      const before = app.invoked.length;
      const { text, asked } = await agent(
        { action: 'notify', node: 'Pixel', title: 'Hi', body: 'There' },
        { choice: 'deny' },
      );
      check(asked, `Nobody was asked: ${text}`);
      check(app.invoked.length === before, 'It was done all the same.');
    },
    async 'agent: the app is in the background'() {
      app.isInBackground = true;
      const { text } = await agent({ action: 'camera_snap', node: 'Pixel', facing: 'back' });
      app.isInBackground = false;
      check(/background|open/i.test(text), text);
      return text.slice(0, 300);
    },
    async 'command line: picture and notification'() {
      const out = await cli('nodes', 'camera', 'snap', '--node', 'Pixel', '--facing', 'back');
      await cli('nodes', 'notify', '--node', 'Pixel', '--title', 'Hi', '--body', 'There');
      return out.replace(/\s+/g, ' ').slice(0, 200);
    },
    async 'rename'() {
      await cli('nodes', 'rename', '--node', 'Laptop', '--name', 'Desk');
      check((await cli('nodes', 'status')).includes('Desk'), 'It kept its name.');
    },
    async 'restart of the phone: both come back'() {
      await phone.restart(1500);
      await app.greeted(camera, 2);
      await app.greeted(app.connections.at(-1), 2);
      await until(
        'the laptop is back',
        async () => {
          const { nodes } = await app.connections.at(-1).client.request('node.list', {});
          return nodes.filter((one) => one.connected).length === 2;
        },
        { timeout: 90_000, every: 1000 },
      );
      const { text } = await agent({ action: 'which', node: 'Desk', bins: ['sh'] });
      check(text.includes('/sh'), text);
    },
    async 'removed'() {
      await cli('nodes', 'remove', '--node', 'Desk');
      const { nodes } = jsonIn(await cli('nodes', 'status', '--json'));
      check(!nodes.some((one) => one.displayName === 'Desk'), JSON.stringify(nodes));
    },
    async 'what the phone refused'() {
      return recorder.refusals().join(' | ');
    },
  },
  {
    async before(context) {
      // The camera needs a word of the owner first, here as in the reference.
      const commands = { allow: ['camera.snap'] };
      const settings = JSON.stringify({ gateway: { nodes: { commands } } });
      await setStage(context, 'node', { settings });
      ({ phone, recorder } = context);
      env = clientHome('node-cli', { url: recorder.url, token: phone.token });
      // Whoever starts with the terminal is asked once for everything.
      const tui = new Tui(env, ['--url', recorder.url, '--token', phone.token]);
      await tui.waitFor(/pairing required/i, { timeout: 90_000 });
      await phone.pair();
      await tui.waitFor(/gateway connected/, { timeout: 90_000 });
      await tui.close();
    },
    async after(context) {
      await laptop?.end();
      await app?.close();
      await clearStage(context);
    },
  },
);
