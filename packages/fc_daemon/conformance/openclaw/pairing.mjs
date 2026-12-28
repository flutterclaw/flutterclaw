// How devices are let in: by request, and with a setup code.
import { App, readSetupCode } from './app.mjs';
import { check, clientHome, jsonIn, openclaw, scenario, start, until } from './lab.mjs';
import { clearStage, setStage } from './stage.mjs';
import { Tui } from './terminal.mjs';

let phone;
let recorder;
const apps = [];

const app = (kind, name) => {
  const made = new App(kind, { name });
  apps.push(made);
  return made;
};
const newCode = async () => (await phone.say(`setup-code ${recorder.url}`, 'setup_code')).code;
const detailsOf = ({ error }) => error?.details ?? {};

await scenario(
  'Pairing',
  {
    async 'request: what the device is told'() {
      const tablet = app('android');
      const { error } = await tablet.connect(recorder.url, 'operator', { token: phone.token });
      check(detailsOf({ error }).code === 'PAIRING_REQUIRED', `${error}`);
      check(detailsOf({ error }).remediationHint === 'Approve it on the phone', `${error}`);
      return error.message;
    },
    async 'request: allowed'() {
      const tablet = apps[0];
      const { scopes } = await phone.pair();
      check(scopes.includes('operator.write'), scopes.join());
      const operator = await tablet.connect(recorder.url, 'operator', { token: phone.token });
      check(operator.hello, `${operator.error}`);
      const { sessions } = await operator.client.request('sessions.list', {});
      check(Array.isArray(sessions), 'no list');
      check(tablet.tokens.operator?.token, 'It got no token of its own.');
    },
    async 'request: the next time with its own token, without the key'() {
      const again = await apps[0].connect(recorder.url, 'operator');
      check(again.hello, `${again.error}`);
    },
    async 'request: denied'() {
      const stranger = app('ios', 'Stranger');
      await stranger.connect(recorder.url, 'operator', { token: phone.token });
      await phone.pair({ accepts: false });
      const { error } = await stranger.connect(recorder.url, 'operator', { token: phone.token });
      check(error, 'It was let in.');
      await phone.pair({ accepts: false });
      return error.message;
    },
    async 'wrong key'() {
      const { error } = await app('ios').connect(recorder.url, 'operator', { token: 'wrong' });
      check(detailsOf({ error }).code === 'AUTH_TOKEN_MISMATCH', `${error}`);
    },
    async 'setup code: an app comes in as node and operator'() {
      const code = readSetupCode(await newCode());
      const url = code.url ?? code.urls[0];
      check(url === recorder.url, JSON.stringify(Object.keys(code)));
      const ios = app('ios', 'Lab iPhone');
      const node = await ios.connect(url, 'node', { bootstrapToken: code.bootstrapToken });
      check(node.hello, `${node.error}`);
      const operator = await ios.connect(url, 'operator');
      check(operator.hello, `${operator.error}`);
      const { nodes } = await operator.client.request('node.list', {});
      const own = nodes.find((one) => one.nodeId === ios.identity.deviceId);
      check(own.connected && own.commands.includes('camera.list'), JSON.stringify(own));
      // Another device cannot use the same code.
      const thief = await app('android').connect(url, 'node', {
        bootstrapToken: code.bootstrapToken,
      });
      check(thief.error, 'The code worked twice.');
      return `the second device hears: ${thief.error.message}`;
    },
    async 'setup code: openclaw node run --pair'() {
      const code = await newCode();
      const env = clientHome('pairing-node');
      const node = start('openclaw', ['node', 'run', '--pair', code, '--display-name', 'Laptop'], {
        env,
      });
      let said = '';
      node.stdout.on('data', (data) => (said += data));
      node.stderr.on('data', (data) => (said += data));
      try {
        const operator = apps[0].connections.at(-1).client;
        await phone.pair();
        await until(
          `the laptop is there: ${said}`,
          async () => {
            const { nodes } = await operator.request('node.list', {});
            return nodes.find((one) => one.displayName === 'Laptop' && one.connected);
          },
          { timeout: 90_000, every: 1000 },
        ).catch((error) => {
          throw new Error(`${error.message}: ${said}`);
        });
      } finally {
        await node.end();
      }
    },
    async 'setup code: a damaged one'() {
      const { error } = await app('ios').connect(recorder.url, 'node', {
        bootstrapToken: 'no-such-code',
      });
      check(error, 'It was let in.');
      return error.message;
    },
    async 'setup code: made by the command line for another device'() {
      const env = clientHome('pairing-cli', { url: recorder.url, token: phone.token });
      const run = () => openclaw(env, ['qr', '--remote', '--json']);
      let made = await run();
      if (made.all.includes('pairing required')) {
        await phone.pair();
        made = await run();
      }
      const { setupCode } = jsonIn(made.all) ?? {};
      check(setupCode, made.all);
      return Object.keys(readSetupCode(setupCode)).join();
    },
    async 'command line: lets another device in, as its own texts say'() {
      const env = clientHome('pairing-cli', { url: recorder.url, token: phone.token });
      const tui = new Tui(env, ['--url', recorder.url, '--token', phone.token]);
      await tui.waitFor(/gateway connected|pairing required/i, { timeout: 90_000 });
      if (/pairing required/i.test(tui.screen)) await phone.pair();
      await tui.waitFor(/gateway connected/, { timeout: 90_000 });
      await tui.close();
      const tablet = app('android', 'Second tablet');
      const { error } = await tablet.connect(recorder.url, 'operator', { token: phone.token });
      const { requestId } = detailsOf({ error });
      check(requestId, `${error}`);
      const list = await openclaw(env, ['devices', 'list']);
      check(list.all.includes('Second tablet'), list.all);
      const { code, all } = await openclaw(env, ['devices', 'approve', requestId]);
      check(code === 0, all);
      const again = await tablet.connect(recorder.url, 'operator', { token: phone.token });
      check(again.hello, `${again.error}`);
      return all.replace(/\s+/g, ' ');
    },
    async 'what the phone refused'() {
      return recorder.refusals().join(' | ');
    },
  },
  {
    async before(context) {
      await setStage(context, 'pairing');
      ({ phone, recorder } = context);
    },
    async after(context) {
      for (const one of apps) await one.close();
      await clearStage(context);
    },
  },
);
