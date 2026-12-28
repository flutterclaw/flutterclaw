// Our own client and our node against the reference gateway.
import fs from 'node:fs';
import { address, check, scenario, start, work } from './lab.mjs';
import { startMockModel } from './mock_model.mjs';
import { RealGateway } from './real_gateway.mjs';

const root = new URL('../../../..', import.meta.url).pathname;
const packages = process.env.FLUTTERCLAW_PACKAGES ?? `${root}/packages`;
let gateway;
let switches;

/** Runs a Dart script against the gateway and answers with its lines. */
async function dart(folder, script, keepsLines = false) {
  const child = start('dart', ['run', script], {
    cwd: `${packages}/${folder}`,
    env: {
      ...gateway.env,
      PUB_CACHE: process.env.PUB_CACHE ?? `${process.env.HOME}/.pub-cache`,
      ...(process.env.OUR_APP_ONLY && { OUR_APP_ONLY: process.env.OUR_APP_ONLY }),
      CONFORMANCE_PATIENCE: process.env.CONFORMANCE_PATIENCE ?? '1',
      OPENCLAW_LAN_URL: `ws://${address}:${gateway.port}`,
      OPENCLAW_URL: gateway.url,
      OPENCLAW_TOKEN: gateway.token,
      OPENCLAW_LIVE_STATE: `${work}/gateway/live.json`,
      OPENCLAW_STOP: switches.stop,
      OPENCLAW_START: switches.start,
    },
  });
  let out = '';
  child.stdout.on('data', (data) => {
    out += data;
    if (keepsLines) process.stdout.write(data);
  });
  child.stderr.on('data', (data) => (out += data));
  const code = await child.gone;
  const checks = out.match(/^  (ok|FAILED) .*/gm) ?? [];
  const failed = checks.filter((line) => line.startsWith('  FAILED'));
  check(code === 0 && checks.length, failed.join('\n') || out.slice(-3000));
  return `${checks.length} checks`;
}

// What docs/connect.md tells people to allow.
const allowed = fs
  .readFileSync(`${root}/docs/connect.md`, 'utf8')
  .match(/commands\.allow \\\n\s+'(\[.+\])'/)[1];

const scripts = fs
  .readdirSync(`${packages}/fc_openclaw/live`)
  .filter((name) => /^s\d/.test(name))
  .sort();

await scenario(
  'Our client and node, OpenClaw gateway',
  {
    ...Object.fromEntries(
      scripts.map((name) => [`live/${name}`, () => dart('fc_openclaw', `live/${name}`)]),
    ),
    async 'the app: commands of docs/connect.md'() {
      // Before these the gateway belongs to its own computer, as after an installation.
      const configure = async (...args) => {
        const { code, all } = await gateway.cli('config', 'set', ...args);
        // The gateway may want to be started again, which nobody does here but us.
        check(code === 0 || all.includes('restart is required'), all);
        await gateway.process.end();
        await gateway.run();
      };
      await configure('gateway.bind', 'lan');
      await configure('tools.exec.mode', 'ask');
      await configure('gateway.nodes.commands.allow', allowed, '--strict-json');
      const { code, all } = await gateway.cli('qr');
      check(code === 0 && all.includes('Setup code'), all);
      return all.replace(/[^\x20-\x7e]+/g, ' ').replace(/\s+/g, ' ').slice(0, 300);
    },
    'the app: client and lending': () =>
      dart('fc_daemon', 'conformance/openclaw/our_app/our_app.dart', true),
  },
  {
    async before(context) {
      context.model = await startMockModel();
      gateway = context.gateway = await RealGateway.start({ model: context.model });
      switches = await gateway.switches();
    },
    async after({ gateway, model }) {
      await gateway?.close();
      model?.close();
    },
  },
);
