// The phone: our headless program, and its owner at the console.
import fs from 'node:fs';
import { createInterface } from 'node:readline';
import { address, cleanEnvironment, daemonBundle, freePort, start, until, work } from './lab.mjs';

export class Phone {
  static async start({ model, name = 'phone', settings, hasApi = false } = {}) {
    const phone = new Phone();
    phone.home = `${work}/${name}`;
    fs.rmSync(phone.home, { recursive: true, force: true });
    phone.port = await freePort();
    phone.hermesPort = await freePort();
    phone.arguments = [
      `--home=${phone.home}`,
      `--port=${phone.hermesPort}`,
      `--openclaw-port=${phone.port}`,
      `--provider-url=${model.url}`,
      '--model=mock-1',
      '--lan',
      '--shell',
      '--verbose',
    ];
    if (hasApi) {
      phone.apiPort = await freePort();
      phone.arguments.push(`--api-port=${phone.apiPort}`);
    }
    if (settings) {
      fs.mkdirSync(`${phone.home}/data`, { recursive: true });
      fs.writeFileSync(`${phone.home}/data/config.json`, settings);
    }
    await phone.run();
    phone.token = (await phone.say('key Conformance', 'key')).token;
    return phone;
  }

  get url() {
    return `ws://${address}:${this.port}`;
  }

  async run() {
    this.events = [];
    this.process = start(`${daemonBundle}/bin/flutterclaw`, this.arguments, {
      env: cleanEnvironment(),
    });
    this.process.stderr.pipe(fs.createWriteStream(`${this.home}.log`, { flags: 'a' }));
    createInterface({ input: this.process.stdout }).on('line', (line) =>
      this.events.push(JSON.parse(line)),
    );
    await this.event('ready', 0, 60_000);
  }

  event(kind, from = 0, timeout = 20_000) {
    return until(
      `the phone says ${kind}`,
      () => {
        const later = this.events.slice(from);
        const failure = later.find((event) => event.event === 'error');
        if (failure) throw new Error(`Phone: ${failure.message}`);
        return later.find((event) => event.event === kind);
      },
      { timeout },
    );
  }

  /** Types a line at the console and waits for the answer of that kind. */
  async say(line, kind) {
    const from = this.events.length;
    this.process.stdin.write(`${line}\n`);
    return this.event(kind, from);
  }

  /** Waits until the agent asks for something, and answers as the owner. */
  async approve(choice, from = 0) {
    await until('a request on the phone', () =>
      this.events.slice(from).some((event) => event.event === 'notice' && event.prompt_id),
    );
    return this.say(`approve ${choice}`, 'approved');
  }

  /** Waits until a device asks to be let in, and answers as the owner. */
  async pair({ accepts = true } = {}) {
    const known = (request) =>
      this.events.some((event) => event.event === 'paired' && event.id === request.id);
    const request = await until('a device asks to be let in', () =>
      this.events.findLast((event) => event.event === 'pairing' && !known(event)),
    );
    await this.say(accepts ? 'pair' : 'pair no', 'paired');
    return request;
  }

  async restart(pause = 0) {
    await this.process.end();
    await new Promise((done) => setTimeout(done, pause));
    await this.run();
  }

  /** Ends without a goodbye, and starts again. */
  async crash(pause = 0) {
    await this.process.kill9();
    await new Promise((done) => setTimeout(done, pause));
    await this.run();
  }

  async close() {
    await this.process.end();
  }
}
