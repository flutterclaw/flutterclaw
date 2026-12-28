// The reference gateway, with an own home, the scripted model and one key.
import fs from 'node:fs';
import http from 'node:http';
import { cleanEnvironment, freePort, openclaw, start, until, work } from './lab.mjs';

const token = 'conformance-shared-token-0123456789';

export class RealGateway {
  static async start({ model, name = 'gateway' }) {
    const gateway = new RealGateway();
    gateway.home = `${work}/${name}`;
    fs.rmSync(gateway.home, { recursive: true, force: true });
    fs.mkdirSync(`${gateway.home}/state`, { recursive: true, mode: 0o700 });
    fs.mkdirSync(`${gateway.home}/work`);
    gateway.port = await freePort();
    gateway.token = token;
    const config = `${gateway.home}/state/openclaw.json`;
    fs.writeFileSync(config, JSON.stringify(configuration(gateway, model)));
    gateway.env = cleanEnvironment({
      HOME: gateway.home,
      OPENCLAW_HOME: gateway.home,
      OPENCLAW_STATE_DIR: `${gateway.home}/state`,
      OPENCLAW_CONFIG_PATH: config,
      OPENCLAW_GATEWAY_PORT: `${gateway.port}`,
    });
    await gateway.run();
    return gateway;
  }

  get url() {
    return `ws://127.0.0.1:${this.port}`;
  }

  async run() {
    this.process = start('openclaw', ['gateway', 'run', '--port', `${this.port}`], {
      env: this.env,
      cwd: `${this.home}/work`,
    });
    const log = fs.createWriteStream(`${this.home}.log`, { flags: 'a' });
    this.process.stdout.pipe(log);
    this.process.stderr.pipe(log);
    await this.ready();
  }

  ready() {
    const test = () =>
      fetch(`http://127.0.0.1:${this.port}/readyz`).then(
        ({ ok }) => ok,
        () => false,
      );
    return until('the gateway is ready', test, { timeout: 120_000, every: 500 });
  }

  /** The command line on the computer of the gateway. */
  cli(...args) {
    return openclaw(this.env, args);
  }

  /** Two programs that stop and start the gateway, for the live scripts. */
  async switches() {
    this.control = http.createServer(async (request, response) => {
      await (request.url === '/stop' ? this.process.end() : this.run());
      response.end('done');
    });
    await new Promise((done) => this.control.listen(0, '127.0.0.1', done));
    const { port } = this.control.address();
    return Object.fromEntries(
      ['stop', 'start'].map((action) => {
        const file = `${this.home}/${action}.sh`;
        const line = `#!/bin/sh\nexec curl -fsS --noproxy '*' http://127.0.0.1:${port}/${action}\n`;
        fs.writeFileSync(file, line, { mode: 0o755 });
        return [action, file];
      }),
    );
  }

  async close() {
    this.control?.close();
    await this.process.end();
  }
}

const cost = { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 };
const modelOf = (id, reasoning, input) => ({
  ...{ id, name: id, reasoning, input, cost },
  ...{ contextWindow: 128_000, maxTokens: 8192 },
});

const configuration = ({ port, home }, model) => ({
  gateway: { mode: 'local', port, bind: 'loopback', auth: { mode: 'token', token } },
  update: { checkOnStart: false },
  telemetry: { enabled: false },
  agents: {
    defaults: {
      workspace: `${home}/work`,
      model: { primary: 'mock/mock-1' },
      skipBootstrap: true,
    },
  },
  models: {
    mode: 'replace',
    providers: {
      mock: {
        ...{ baseUrl: model.url, apiKey: 'mock-key', api: 'openai-completions' },
        models: [
          modelOf('mock-1', false, ['text', 'image']),
          modelOf('mock-reasoning', true, ['text']),
        ],
      },
    },
  },
});
