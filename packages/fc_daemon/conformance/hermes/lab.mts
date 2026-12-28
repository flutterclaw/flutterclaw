// What every script here needs: the phone, its owner, the model, and programs
// that end when the script does.
import { spawn, spawnSync, type ChildProcess } from 'node:child_process'
import { appendFileSync, existsSync, mkdirSync, openSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { createConnection } from 'node:net'
import { basename } from 'node:path'
import { createInterface } from 'node:readline'

const need = (name: string) => process.env[name] || (console.error(`${name} is not set; use run.sh`), process.exit(64))
/** A built checkout of Hermes, its Python environment, and where this run writes. */
export const HERMES = need('HERMES_SRC'), VENV = need('HERMES_VENV'), OUT = need('OUT'), DAEMON = need('DAEMON')
export const HERE = import.meta.dirname, SCRIPT = basename(process.argv[1], '.mts')
export const sleep = (ms: number) => new Promise<void>(done => setTimeout(done, ms))

const running = new Set<ChildProcess>()
/** Starts a program in a process group of its own, so that all it starts can be ended. */
export function start(command: string[], o: { log?: string; env?: Record<string, string>; cwd?: string; pipe?: boolean } = {}): ChildProcess {
  const log = o.log ? openSync(`${OUT}/${o.log}`, 'a') : 'ignore'
  const child = spawn(command[0], command.slice(1), { cwd: o.cwd, env: { ...process.env, ...o.env }, detached: true, stdio: o.pipe ? ['pipe', 'pipe', log] : ['ignore', log, log] })
  running.add(child); child.once('exit', () => running.delete(child))
  return child
}
export async function stop(child: ChildProcess, signal: NodeJS.Signals = 'SIGTERM') {
  if (child.exitCode !== null || child.signalCode !== null) return
  const gone = new Promise(done => child.once('exit', done))
  process.kill(-child.pid!, signal)
  if (!await Promise.race([gone.then(() => true), sleep(8000)])) process.kill(-child.pid!, 'SIGKILL')
  await gone
}
const endAll = () => { for (const child of running) try { process.kill(-child.pid!, 'SIGKILL') } catch { /* gone */ } }
process.on('exit', endAll); process.on('SIGINT', () => process.exit(130)); process.on('SIGTERM', () => process.exit(143))

export async function listening(port: number, ms = 60000) {
  for (const end = Date.now() + ms; ;) {
    if (await new Promise<boolean>(done => { const s = createConnection(port, '127.0.0.1', () => { s.destroy(); done(true) }); s.on('error', () => done(false)) })) return
    if (Date.now() > end) throw new Error(`nothing listens on ${port}`)
    await sleep(100)
  }
}
export async function until<T>(what: string, look: () => T | Promise<T>, ms = 20000): Promise<NonNullable<T>> {
  for (const end = Date.now() + ms; ;) {
    const found = await look()
    if (found) return found
    if (Date.now() > end) throw new Error(`did not happen in ${ms / 1000} s: ${what}`)
    await sleep(50)
  }
}
export function check(is: unknown, what: string): asserts is { if (!is) throw new Error(what) }
/** Runs a command line to its end. */
export async function run(command: string[], o: { env?: Record<string, string>; cwd?: string; input?: string; ms?: number } = {}) {
  const child = spawn(command[0], command.slice(1), { cwd: o.cwd, env: { ...process.env, ...o.env }, detached: true })
  running.add(child); let text = ''
  child.stdout.on('data', d => { text += d }); child.stderr.on('data', d => { text += d }); child.stdin.end(o.input ?? '')
  const timer = setTimeout(() => { text += '\n[ended after its time]'; process.kill(-child.pid!, 'SIGKILL') }, o.ms ?? 60000)
  const code = await new Promise<number>(done => child.once('close', c => done(c ?? -1)))
  clearTimeout(timer); running.delete(child)
  return { code, text }
}

let model: ChildProcess | null = null
export async function startModel() {
  if (model) return
  model = start(['python3', '-I', `${HERE}/model.py`, '18999', `${OUT}/model.jsonl`], { log: 'model.log' })
  await listening(18999)
}

export interface Line { event: string; [key: string]: any }
/** The phone: the daemon, with its owner at the console. Ports as in the app. */
export class Phone {
  key = ''; lines: Line[] = []; work: string
  protected child!: ChildProcess
  private proxy?: ChildProcess
  /** With empty data, in a folder named after the script. */
  constructor(readonly name = SCRIPT, readonly port = 9120, readonly apiPort = 8642) {
    rmSync(`${OUT}/${name}`, { recursive: true, force: true })
    this.work = `${OUT}/${name}/data/agents/default/workspace`
  }
  /** Through the proxy, which writes the log. */
  get base() { return `http://192.168.1.20:${this.port + 100}` }
  /** Without it, as the guides say. */
  get direct() { return `http://192.168.1.20:${this.port}` }
  get api() { return `http://192.168.1.20:${this.apiPort}` }
  get socket() { return `${this.base.replace('http', 'ws')}/api/ws?token=${this.key}` }
  get log() { return `${OUT}/${this.name}.wire.jsonl` }
  async start() {
    await startModel()
    this.lines = []
    this.child = start([DAEMON, '--home', `${OUT}/${this.name}`, '--lan', '--port', `${this.port}`, '--openclaw-port', `${this.port + 9669}`, '--api-port', `${this.apiPort}`,
      '--provider-url', 'http://127.0.0.1:18999/v1', '--model', 'mock-1', '--shell', '-v'], { log: `${this.name}.log`, pipe: true })
    createInterface({ input: this.child.stdout! }).on('line', line => { try { this.lines.push(JSON.parse(line)) } catch { appendFileSync(`${OUT}/${this.name}.log`, line + '\n') } })
    await until('the phone starts', () => { if (this.child.exitCode !== null) throw new Error(`the phone ended: ${readFileSync(`${OUT}/${this.name}.log`, 'utf8').slice(-600)}`); return this.lines.find(l => l.event === 'ready') }, 60000)
    this.key = this.lines.find(l => l.event === 'key')!.token
    await this.record()
    return this
  }
  /** Puts the proxy in front, once: it outlives a restart. */
  protected async record() {
    if (!this.proxy) {
      this.proxy = start(['python3', '-I', `${HERE}/proxy.py`, `${this.port + 100}`, `${this.port}`, this.log], { log: `${this.name}.proxy.log` })
      await listening(this.port + 100)
    }
  }
  /** Says something as the owner and waits for the answer. */
  async say(line: string, event: string): Promise<Line> {
    const from = this.lines.length
    this.child.stdin!.write(line + '\n')
    const said = await until(`${event} after "${line.split(' ')[0]}"`, () => this.lines.slice(from).find(l => l.event === event || l.event === 'error'))
    check(said.event === event, `the phone answered ${JSON.stringify(said)}`)
    return said
  }
  async next(event: string, from = 0, ms = 20000) { return until(`the phone says ${event}`, () => this.lines.slice(from).find(l => l.event === event), ms) }
  /** The system ends the app without a word. The next start reads the same data. */
  async kill() { await stop(this.child, 'SIGKILL') }
  async restart() { await this.kill(); const key = this.key; await this.start(); this.key = key }
  async stop() { await stop(this.child); if (this.proxy) await stop(this.proxy); this.proxy = undefined }
  /** Nothing gets through any more, and nobody is told, as when a Wi-Fi is left. */
  cut() { for (const way of ['--sport', '--dport']) iptables('-I', way, this.port + 100) }
  heal() { for (const way of ['--sport', '--dport']) iptables('-D', way, this.port + 100) }
  file(path: string, content: string) { mkdirSync(`${this.work}/${path}`.replace(/\/[^/]*$/, ''), { recursive: true }); writeFileSync(`${this.work}/${path}`, content) }
  /** What clients asked and were refused, since the start of the log or [from]. */
  wire(): any[] { return existsSync(this.log) ? readFileSync(this.log, 'utf8').split('\n').filter(Boolean).map(l => JSON.parse(l)) : [] }
}
/** A real Hermes gateway in the place of the phone, to see what it does itself. */
export class RealHermes extends Phone {
  readonly env: Record<string, string>
  constructor(port = 9120, apiPort = 8642) {
    super('hermes', port, apiPort); this.work = `${OUT}/homes/work`; mkdirSync(this.work, { recursive: true })
    this.env = hermesHome('gateway', `model: {provider: custom:mock, default: mock-1}
providers: {mock: {name: Mock, base_url: "http://127.0.0.1:18999/v1", api_key: none, transport: chat_completions, default_model: mock-1, discover_models: false, models: {mock-1: {context_length: 200000}, mock-2-reasoning: {context_length: 200000}}}}
webapp: {enabled: true, host: 127.0.0.1, port: ${port}}
approvals: {mode: manual, timeout: 120}
terminal: {backend: local, cwd: ${OUT}/homes/work}
updates: {check: false}
plugins: {enabled: [hermes-mobile-app-connector], disabled: [google, qqbot, weixin]}
telemetry: {shared_metrics: {enabled: false, send: false, offer_version: 2}}
`)
  }
  override get base() { return `http://127.0.0.1:${this.port + 100}` }
  override get direct() { return `http://127.0.0.1:${this.port}` }
  override get api() { return `http://127.0.0.1:${this.apiPort}` }
  override async start() {
    await startModel()
    this.child = start(['hermes', 'gateway', 'run', '-v', '--no-supervise'], { log: 'hermes.log', env: { ...this.env, API_SERVER_KEY: 'lab-api-server-key-0123456789', API_SERVER_ENABLED: 'true', API_SERVER_PORT: `${this.apiPort}` }, cwd: HERMES })
    await until('Hermes starts', async () => (await fetch(`${this.direct}/api/status`).catch(() => null))?.ok, 240000)
    this.key = readFileSync(`${this.env.HERMES_HOME}/webapp/session-token`, 'utf8').trim()
    await this.record()
    return this
  }
  override async say(line: string): Promise<Line> { throw new Error(`a computer has no owner at a console for "${line}"`) }
}
/** What the scripts talk to: the phone, or a real Hermes with TARGET=hermes. */
export const gateway = () => (process.env.TARGET === 'hermes' ? new RealHermes() : new Phone()).start()

function iptables(action: string, way: string, port: number) {
  const r = spawnSync('iptables', [action, 'INPUT', '-p', 'tcp', way, `${port}`, '-j', 'DROP'], { encoding: 'utf8' })
  if (r.status) throw new Error(r.stderr)
}

/** An environment in which a Hermes program knows only what is given here. */
export function hermesHome(name: string, config = ''): Record<string, string> {
  const home = `${OUT}/homes/${name}`; rmSync(home, { recursive: true, force: true }); mkdirSync(`${home}/cwd`, { recursive: true })
  writeFileSync(`${home}/config.yaml`, config || `model: {provider: custom:mock, default: mock-1}
providers: {mock: {name: Mock, base_url: "http://127.0.0.1:18999/v1", api_key: none, transport: chat_completions, discover_models: false, models: {mock-1: {context_length: 200000}}}}
updates: {check: false}
telemetry: {shared_metrics: {enabled: false, send: false, offer_version: 2}}
`)
  return { HOME: home, HERMES_HOME: home, HERMES_NODE: process.execPath, HERMES_TUI_DIR: `${HERMES}/ui-tui`, HERMES_DISABLE_TELEMETRY: '1', DO_NOT_TRACK: '1', PYTHONDONTWRITEBYTECODE: '1' }
}

export interface Result { client: string; feature: string; result: 'works' | 'fails' | 'not offered'; note?: string }
const results: Result[] = []
/** Runs one scenario and writes its result down; a failure does not end the others. */
export async function scenario(client: string, feature: string, body: () => Promise<string | void>) {
  if (process.env.ONLY && !new RegExp(process.env.ONLY, 'i').test(feature)) return
  const from = Date.now(); let r: Result
  try { r = { client, feature, result: 'works', note: await body() || undefined } }
  catch (error) { r = { client, feature, result: 'fails', note: error instanceof Error ? error.message.slice(0, 700) : String(error) } }
  results.push(r); appendFileSync(`${OUT}/results.jsonl`, JSON.stringify({ at: new Date().toISOString(), ...r }) + '\n')
  console.log(`${r.result === 'works' ? 'ok  ' : 'FAIL'} ${client}: ${feature} (${((Date.now() - from) / 1000).toFixed(1)} s)${r.note ? ` ${r.note}` : ''}`)
}
export function finish(): never { process.exit(results.some(r => r.result === 'fails') ? 1 : 0) }

/** A program in a terminal, driven as a person would, by what is on the screen. */
export class Screen {
  private answers: ((a: any) => void)[] = []
  private child: ChildProcess
  constructor(command: string[], env: Record<string, string>, cwd: string) {
    this.child = start([`${VENV}/bin/python`, '-I', `${HERE}/screen.py`, ...command], { env, cwd, pipe: true, log: 'screen.log' })
    createInterface({ input: this.child.stdout! }).on('line', line => this.answers.shift()?.(JSON.parse(line)))
    this.child.once('exit', () => { for (const answer of this.answers.splice(0)) answer({ missing: 'the program ended', screen: '' }) })
  }
  private order(o: any): Promise<any> { return new Promise(done => { this.answers.push(done); this.child.stdin!.write(JSON.stringify(o) + '\n') }) }
  async type(text: string) { await this.order({ type: text }); await sleep(150) }
  async key(name: string) { await this.order({ key: name }); await sleep(150) }
  async enter(text: string) { await this.type(text); await sleep(200); await this.key('enter') }
  async wait(regex: string, ms = 20000): Promise<string> {
    const a = await this.order({ wait: regex, ms })
    if (a.missing) throw new Error(`not on the screen: ${regex}\n${a.screen.split('\n').filter((l: string) => l.trim()).slice(-14).join('\n')}`)
    return a.screen
  }
  /** Everything that was shown, also what scrolled away. */
  async text(): Promise<string> { return (await this.order({ screen: true })).screen }
  async save(name: string) { writeFileSync(`${OUT}/${name}.txt`, await this.text()) }
  async end() { await stop(this.child, 'SIGKILL') }
}
