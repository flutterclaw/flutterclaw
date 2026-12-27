// The official terminal client in a terminal nobody sees. What a scenario
// reads is the screen a person would see, not the bytes that made it.
import { requirePackage, requireTerminal, sleep, until } from './lab.mjs';

const { spawn } = requirePackage('@lydell/node-pty');
const { Terminal } = requireTerminal('@xterm/headless');

export class Tui {
  constructor(env, args, { columns = 110, rows = 45 } = {}) {
    this.terminal = new Terminal({
      cols: columns,
      rows,
      scrollback: 5000,
      allowProposedApi: true,
    });
    this.process = spawn('openclaw', ['tui', ...args], {
      name: 'xterm-256color',
      cols: columns,
      rows,
      env,
    });
    this.process.onData((data) => this.terminal.write(data));
    // The client asks the terminal who it is.
    this.terminal.onData((data) => this.process.write(data));
    this.gone = new Promise((done) =>
      this.process.onExit((event) => {
        this.hasExited = true;
        done(event);
      }),
    );
  }

  /** Everything that was printed, also what has scrolled away. */
  get text() {
    const buffer = this.terminal.buffer.active;
    const lines = [];
    for (let i = 0; i < buffer.length; i++) {
      lines.push(buffer.getLine(i).translateToString(true));
    }
    return lines.join('\n').trimEnd();
  }

  get screen() {
    return this.text.split('\n').slice(-this.terminal.rows).join('\n');
  }

  count(words) {
    return this.text.split(words).length - 1;
  }

  async type(text) {
    this.process.write(text);
    await sleep(300);
  }

  async submit(line) {
    await this.type(line);
    // With a menu of commands open, the first Enter only completes the line.
    this.process.write('\r');
    await sleep(200);
  }

  async waitFor(words, { times = 1, timeout = 40_000 } = {}) {
    const isThere = () =>
      words instanceof RegExp ? words.test(this.text) : this.count(words) >= times;
    try {
      await until(`${words} on the screen`, isThere, { timeout });
    } catch (error) {
      const last = this.screen.split('\n').filter((line) => line.trim()).slice(-24);
      throw new Error(`${error.message}\n${last.join('\n')}`);
    }
  }

  async close() {
    if (this.hasExited) return;
    this.process.kill('SIGTERM');
    await Promise.race([this.gone, sleep(4000)]);
    if (!this.hasExited) this.process.kill('SIGKILL');
  }
}
