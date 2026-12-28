// Older releases of the official programs in front of the phone. OLD_CLIENTS
// names the folders they were installed to with `npm install -g --prefix`.
import fs from 'node:fs';
import { App, readSetupCode } from './app.mjs';
import { check, clientHome, openclaw, scenario, sleep } from './lab.mjs';
import { clearStage, setStage } from './stage.mjs';
import { Tui } from './terminal.mjs';

let phone;
let recorder;
const apps = [];
const parts = {};
const shorten = (text) => text.replace(/\s+/g, ' ').trim().slice(0, 700);

for (const prefix of (process.env.OLD_CLIENTS ?? '').split(':').filter(Boolean)) {
  const manifest = `${prefix}/lib/node_modules/openclaw/package.json`;
  const { version } = JSON.parse(fs.readFileSync(manifest));
  const home = () => {
    const env = clientHome(`old-${version}`, { url: recorder.url, token: phone.token });
    // Before 2026.5.12 the programs refuse a plain address that is not their own.
    return { ...env, OPENCLAW_ALLOW_INSECURE_PRIVATE_WS: '1', PATH: `${prefix}/bin:${env.PATH}` };
  };
  parts[`${version}: terminal client`] = async () => {
    const open = () => new Tui(home(), ['--url', recorder.url, '--token', phone.token]);
    let tui = open();
    let note = '';
    try {
      await tui.waitFor(/pairing required|protocol mismatch|\n (gateway )?(re)?connected/i, {
        timeout: 90_000,
      });
      await sleep(1500);
      if (/protocol mismatch/i.test(tui.text)) return shorten(tui.screen);
      if (/pairing required/i.test(tui.text)) {
        await phone.pair();
        await sleep(15_000);
        if (!/\n (gateway )?(re)?connected/.test(tui.screen)) {
          await tui.close();
          tui = open();
          note = ', but only when started again after the owner agreed';
        }
      }
      await tui.waitFor(/\n (gateway )?(re)?connected/, { timeout: 60_000 });
      await tui.submit('hello');
      await tui.waitFor('Mock reply to: hello');
      await tui.submit('again');
      await tui.waitFor('Mock reply to: again');
      return `pairs and chats${note}`;
    } finally {
      await tui.close();
    }
  };
  parts[`${version}: command line`] = async () => {
    const { code, all } = await openclaw(home(), ['agent', '--agent', 'main', '-m', 'hi']);
    if (/protocol mismatch/i.test(all)) return shorten(all);
    check(code === 0 && all.includes('Mock reply to: hi'), all);
  };
}

await scenario(
  'Versions',
  {
    ...parts,
    async 'protocol 3: an operator is refused, and told why'() {
      const old = new App('android', { name: 'Old app' });
      apps.push(old);
      const auth = { token: phone.token };
      const { error } = await old.connect(recorder.url, 'operator', auth, { maxProtocol: 3 });
      check(error.details?.code === 'PROTOCOL_MISMATCH', `${error}`);
      return error.message;
    },
    async 'protocol 3: a node still works'() {
      const { code } = await phone.say(`setup-code ${recorder.url}`, 'setup_code');
      const { bootstrapToken } = readSetupCode(code);
      const old = new App('android', { name: 'Old node' });
      apps.push(old);
      const node = await old.connect(recorder.url, 'node', { bootstrapToken }, { maxProtocol: 3 });
      check(node.hello, `${node.error}`);
      return `greeted with protocol ${node.hello.protocol}`;
    },
  },
  {
    async before(context) {
      await setStage(context, 'versions');
      ({ phone, recorder } = context);
    },
    async after(context) {
      for (const app of apps) await app.close();
      await clearStage(context);
    },
  },
);
