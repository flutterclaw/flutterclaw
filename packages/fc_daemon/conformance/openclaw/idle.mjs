// Ten minutes in which nothing happens, with the clients left open.
import { App, readSetupCode } from './app.mjs';
import { Page } from './browser.mjs';
import { check, clientHome, scenario, serveControlUi, sleep, start, until } from './lab.mjs';
import { clearStage, setStage } from './stage.mjs';
import { Tui } from './terminal.mjs';

const minutes = Number(process.env.IDLE_MINUTES ?? 10.5);
let phone;
let recorder;
let site;
let ui;
let tui;
let laptop;
let oldCode;
let before;

const connections = () => Math.max(...recorder.frames.map((frame) => frame.connection));
const closed = () => recorder.frames.filter((frame) => frame.close).length;

await scenario(
  'Idle',
  {
    async 'connections survive'() {
      const from = Date.now();
      await sleep(minutes * 60_000);
      const seen = recorder.frames.filter(({ at }) => at > from);
      check(connections() === before.connections, `${connections()} instead of ${before.connections}`);
      check(closed() === before.closed, 'A connection ended.');
      const kinds = {};
      for (const { from: side, frame } of seen) {
        const kind = `${side} ${frame?.event ?? frame?.method ?? frame?.type}`;
        kinds[kind] = (kinds[kind] ?? 0) + 1;
      }
      return JSON.stringify(kinds);
    },
    async 'TUI goes on'() {
      await tui.submit('still there');
      await tui.waitFor('Mock reply to: still there');
    },
    async 'Control UI goes on'() {
      await ui.waitFor('Mock reply to: still there');
      await ui.send('me too');
      await ui.waitFor('Mock reply to: me too');
    },
    async 'node goes on'() {
      const { ok, commands } = await phone.say('node', 'node');
      check(ok && commands.includes('system.which'), commands.join());
    },
    async 'setup code has run out'() {
      const { error } = await new App('ios').connect(recorder.url, 'node', {
        bootstrapToken: oldCode,
      });
      check(error, 'It was let in.');
      return error.message;
    },
  },
  {
    async before(context) {
      site = await serveControlUi();
      await setStage(context, 'idle', {
        settings: JSON.stringify({ gateway: { allowed_origins: [site.origin] } }),
      });
      ({ phone, recorder } = context);
      const newCode = async () => (await phone.say(`setup-code ${recorder.url}`, 'setup_code')).code;
      oldCode = readSetupCode(await newCode()).bootstrapToken;
      tui = new Tui(clientHome('idle-tui'), ['--url', recorder.url, '--token', phone.token]);
      await tui.waitFor(/pairing required/i, { timeout: 90_000 });
      await phone.pair();
      await tui.waitFor(/gateway connected/, { timeout: 60_000 });
      ui = await Page.open(site.origin, 'idle');
      await ui.signIn(recorder.url, phone.token);
      await ui.waitFor('Approve this browser');
      await phone.pair();
      await ui.composer.waitFor({ timeout: 40_000 });
      const args = ['node', 'run', '--pair', await newCode(), '--display-name', 'Laptop'];
      laptop = start('openclaw', args, { env: clientHome('idle-node'), stdio: 'ignore' });
      await phone.pair();
      await until(
        'the laptop is in',
        () => recorder.frames.some(({ frame }) => frame?.method === 'node.skills.update'),
        { timeout: 60_000 },
      );
      await sleep(5000);
      before = { connections: connections(), closed: closed() };
    },
    async after(context) {
      await laptop?.end();
      await tui?.close();
      await ui?.close();
      site?.close();
      await clearStage(context);
    },
  },
);
