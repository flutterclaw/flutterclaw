// Where things are, how programs are started, and how results are kept.
import { spawn } from 'node:child_process';
import fs from 'node:fs';
import http from 'node:http';
import { createRequire } from 'node:module';
import net from 'node:net';
import os from 'node:os';
import path from 'node:path';

/** Holds the official package in `prefix/` and Node in `node24/`. */
export const lab = process.env.OPENCLAW_LAB ?? '/home/user/lab/openclaw';
export const packageRoot = `${lab}/prefix/lib/node_modules/openclaw`;
export const work =
  process.env.CONFORMANCE_WORK ?? fs.mkdtempSync(path.join(os.tmpdir(), 'claw-conformance-'));
export const daemonBundle = process.env.FLUTTERCLAW_BUNDLE ?? `${work}/build/bundle`;
/** Where the phone listens: an address of a home network under `lan.py`. */
export const address = process.env.CONFORMANCE_ADDRESS ?? '127.0.0.1';
/** How much longer than usual to wait on a computer that is busy. */
const patience = Number(process.env.CONFORMANCE_PATIENCE ?? 1);
export const shots = `${work}/shots`;
export const resultsFile = `${work}/results.jsonl`;
export const requirePackage = createRequire(`${packageRoot}/package.json`);
export const requireTerminal = createRequire(`${lab}/term/package.json`);
export const requireBrowser = createRequire(
  process.env.PLAYWRIGHT_PACKAGE ?? '/opt/node22/lib/node_modules/playwright/package.json',
);
fs.mkdirSync(shots, { recursive: true });
fs.mkdirSync(`${work}/tmp`, { recursive: true });

export const sleep = (ms) => new Promise((done) => setTimeout(done, ms));

/** Neither a proxy nor a key of this computer reaches the programs under test. */
export function cleanEnvironment(extra = {}) {
  const { PATH, LANG = 'C.UTF-8' } = process.env;
  return {
    PATH: `${lab}/node24/bin:${lab}/prefix/bin:${PATH}`,
    LANG,
    TMPDIR: `${work}/tmp`,
    HOME: `${work}/home`,
    OPENCLAW_NO_AUTO_UPDATE: '1',
    OPENCLAW_OFFLINE: '1',
    OPENCLAW_DISABLE_BONJOUR: '1',
    CLAWHUB_DISABLE_TELEMETRY: '1',
    DO_NOT_TRACK: '1',
    ...extra,
  };
}

/** The home of one official client, with nothing in it but where its gateway is. */
export function clientHome(name, { url, token } = {}) {
  const home = `${work}/clients/${name}`;
  fs.mkdirSync(`${home}/state`, { recursive: true });
  const config = `${home}/state/openclaw.json`;
  if (url) {
    const gateway = { mode: 'remote', remote: { url, token } };
    fs.writeFileSync(config, JSON.stringify({ gateway, update: { checkOnStart: false } }));
  }
  return cleanEnvironment({
    HOME: home,
    OPENCLAW_HOME: home,
    OPENCLAW_STATE_DIR: `${home}/state`,
    OPENCLAW_CONFIG_PATH: config,
    XDG_CONFIG_HOME: `${home}/.config`,
    XDG_CACHE_HOME: `${home}/.cache`,
    XDG_DATA_HOME: `${home}/.local/share`,
  });
}

/** Forgets the homes of earlier runs whose name begins with `name`. */
export function forgetClients(name) {
  const homes = `${work}/clients`;
  for (const home of fs.existsSync(homes) ? fs.readdirSync(homes) : []) {
    if (home.startsWith(name)) fs.rmSync(`${homes}/${home}`, { recursive: true, force: true });
  }
}

export async function freePort() {
  const server = net.createServer().listen(0, '127.0.0.1');
  await new Promise((done) => server.once('listening', done));
  const { port } = server.address();
  await new Promise((done) => server.close(done));
  return port;
}

const running = new Set();
const endAll = () => running.forEach((child) => kill(child, 'SIGKILL'));
process.on('exit', endAll);
for (const signal of ['SIGINT', 'SIGTERM']) process.on(signal, () => process.exit(1));

function kill(child, signal) {
  // Each child leads its own group: the official launcher starts more.
  try {
    process.kill(-child.pid, signal);
  } catch {}
}

/** Starts a program in a process group of its own, which ends with this one. */
export function start(command, args, options = {}) {
  const child = spawn(command, args, { detached: true, ...options });
  running.add(child);
  child.gone = new Promise((done) =>
    child.once('exit', (code, signal) => {
      running.delete(child);
      done(code ?? signal);
    }),
  );
  /** As when the system takes the memory: nothing is written any more. */
  child.kill9 = async () => {
    kill(child, 'SIGKILL');
    await child.gone;
  };
  child.end = async () => {
    kill(child, 'SIGTERM');
    const timer = setTimeout(() => kill(child, 'SIGKILL'), 8000);
    await child.gone;
    clearTimeout(timer);
    kill(child, 'SIGKILL');
  };
  return child;
}

/** Runs the official command line to its end. */
export async function openclaw(env, args, { timeout = 90_000, input } = {}) {
  const child = start('openclaw', args, { env });
  let out = '';
  let err = '';
  child.stdout.on('data', (data) => (out += data));
  child.stderr.on('data', (data) => (err += data));
  child.stdin.end(input);
  const timer = setTimeout(() => kill(child, 'SIGKILL'), timeout * patience);
  const code = await child.gone;
  clearTimeout(timer);
  return { code, out, err, all: out + err };
}

/** The first JSON value in what a program printed. */
export function jsonIn(text) {
  for (const match of text.matchAll(/^[[{]/gm)) {
    const rest = text.slice(match.index);
    for (let end = rest.length; end > 0; end = rest.lastIndexOf('\n', end - 1)) {
      try {
        return JSON.parse(rest.slice(0, end));
      } catch {}
    }
  }
  return undefined;
}

export async function until(what, test, { timeout = 30_000, every = 100 } = {}) {
  const end = Date.now() + timeout * patience;
  for (;;) {
    const value = await test();
    if (value) return value;
    if (Date.now() > end) throw new Error(`Timed out: ${what}`);
    await sleep(every);
  }
}

/**
 * Serves the published Control UI, as a gateway on this computer would, which
 * also asks for its secret.
 */
export async function serveControlUi() {
  const root = `${packageRoot}/dist/control-ui`;
  const types = {
    '.js': 'text/javascript',
    '.css': 'text/css',
    '.html': 'text/html',
    '.json': 'application/json',
    '.svg': 'image/svg+xml',
    '.png': 'image/png',
    '.woff2': 'font/woff2',
    '.wasm': 'application/wasm',
  };
  const server = http.createServer((request, response) => {
    const name = decodeURIComponent(request.url.split('?')[0]);
    let file = path.join(root, path.normalize(name));
    if (!file.startsWith(root)) return response.writeHead(403).end();
    if (!fs.existsSync(file) || fs.statSync(file).isDirectory()) {
      if (path.extname(file) || name.startsWith('/api/')) return response.writeHead(404).end();
      file = `${root}/index.html`;
    }
    const type = types[path.extname(file)] ?? 'application/octet-stream';
    response.writeHead(200, { 'content-type': type });
    // Pages below the first level need absolute addresses, as the gateway writes them.
    const absolute = (html) =>
      html
        .replaceAll('"./', '"/')
        .replace('<html', '<html data-openclaw-control-ui-base-path=""');
    response.end(type === 'text/html' ? absolute(fs.readFileSync(file, 'utf8')) : fs.readFileSync(file));
  });
  const { WebSocketServer } = requirePackage('ws');
  new WebSocketServer({ server }).on('connection', (socket) => {
    const payload = { nonce: 'conformance', ts: Date.now() };
    socket.send(JSON.stringify({ type: 'event', event: 'connect.challenge', payload }));
    socket.on('message', (data) => {
      const error = {
        code: 'INVALID_REQUEST',
        message: 'unauthorized: gateway token missing',
        details: { code: 'AUTH_TOKEN_MISSING', authReason: 'token_missing' },
      };
      socket.send(JSON.stringify({ type: 'res', id: JSON.parse(data).id, ok: false, error }));
      socket.close(1008, 'unauthorized');
    });
  });
  await new Promise((done) => server.listen(0, '127.0.0.1', done));
  const { port } = server.address();
  return { origin: `http://127.0.0.1:${port}`, close: () => server.close() };
}

/**
 * Runs the parts of one scenario. A part that throws failed; the others still
 * run. With arguments, only the parts whose name contains one of them.
 */
export async function scenario(client, parts, { before, after } = {}) {
  const only = process.argv.slice(2);
  let failures = 0;
  const note = (feature, result, detail) => {
    if (result === 'failed') failures++;
    const line = { client, feature, result, detail, at: new Date().toISOString() };
    fs.appendFileSync(resultsFile, `${JSON.stringify(line)}\n`);
    console.log(`${result.padEnd(6)} ${client}: ${feature}${detail ? `: ${detail}` : ''}`);
  };
  const context = {};
  try {
    await before?.(context);
    for (const [feature, part] of Object.entries(parts)) {
      if (only.length && !only.some((word) => feature.includes(word))) continue;
      try {
        note(feature, 'ok', await part(context));
      } catch (error) {
        note(feature, 'failed', `${error.message ?? error}`.slice(0, 1500));
        await context.onFailure?.(feature);
      }
    }
  } catch (error) {
    note('start', 'failed', `${error.stack ?? error}`.slice(0, 1500));
  } finally {
    await after?.(context);
  }
  process.exit(failures ? 1 : 0);
}

export function check(isTrue, message) {
  if (!isTrue) throw new Error(message);
}
