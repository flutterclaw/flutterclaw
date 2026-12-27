// The TypeScript client that Hermes Desktop and the web app are built on, with
// a memory of what it was told.
import { randomUUID } from 'node:crypto'
import { appendFileSync } from 'node:fs'
import { HERMES, OUT, check, sleep, until } from './lab.mts'

const { JsonRpcGatewayClient } = await import(`${HERMES}/apps/shared/src/json-rpc-gateway.ts`) as any

/** How a client gets in: an access key in the address, or a login that buys a ticket for each socket. */
export type Access = { token: string } | { bearer: string }

export class Client extends JsonRpcGatewayClient {
  seen: any[] = []; asked: any[] = []
  constructor(readonly base: string, readonly access: Access, readonly trace?: string, readonly identity: any = { name: 'hermes-conformance', version: '1.0.6', kind: 'desktop' }) {
    super({ requestIdPrefix: 'r', heartbeatIntervalMs: 15000, requestTimeoutMs: 60000, socketFactory: (url: string) => this.dial(url) })
    this.onAny((e: any) => { this.seen.push(e) })
    this.onRequest((r: any) => { this.asked.push(r); return r.method === 'clarify' })
  }
  clientIdentity() { return this.identity }
  private dial(url: string) {
    const socket = new WebSocket(url)
    if (this.trace) {
      const write = (dir: string, data: string) => appendFileSync(`${OUT}/${this.trace}`, JSON.stringify({ dir, frame: JSON.parse(data) }) + '\n')
      const send = socket.send.bind(socket)
      socket.send = (data: any) => { write('c2s', String(data)); send(data) }
      socket.addEventListener('message', m => write('s2c', String(m.data)))
    }
    return socket
  }
  async address() {
    const socket = this.base.replace(/^http/, 'ws') + '/api/ws'
    if ('token' in this.access) return `${socket}?token=${encodeURIComponent(this.access.token)}`
    const r = await this.http('POST', '/api/auth/ws-ticket')
    return `${socket}?ticket=${r.ticket}`
  }
  async open() {
    const from = this.seen.length
    await this.connect(await this.address())
    await until('gateway.ready', () => this.seen.slice(from).find(e => e.type === 'gateway.ready'))
    await this.waitForCapabilities()
    return this
  }
  headers(): Record<string, string> { return 'token' in this.access ? { 'X-Hermes-Session-Token': this.access.token } : { Authorization: `Bearer ${this.access.bearer}` } }
  async raw(method: string, path: string, body?: unknown) {
    return fetch(this.base + path, { method, headers: { ...this.headers(), ...(body === undefined ? {} : { 'Content-Type': 'application/json' }) }, body: body === undefined ? undefined : JSON.stringify(body) })
  }
  async http(method: string, path: string, body?: unknown): Promise<any> {
    const r = await this.raw(method, path, body), text = await r.text()
    check(r.ok, `${method} ${path}: ${r.status} ${text.slice(0, 300)}`)
    return text ? JSON.parse(text) : null
  }
  /** The code of the refusal, or fails when it was not refused. */
  async refused(method: string, params: any): Promise<number> {
    try { await this.request(method, params) } catch (e: any) { return e.code }
    throw new Error(`${method} was not refused`)
  }
  async create(extra: any = {}): Promise<string> { return (await this.request('session.create', { source: 'gui', request_id: randomUUID(), ...extra })).session_id }
  submit(id: string, text: string, extra: any = {}) { return this.request('prompt.submit', { session_id: id, text, submission_id: randomUUID(), clarify_batch: true, ...extra }) }
  /** The first event of [type] after [from] in a chat. */
  event(id: string, type: string, from = 0, ms = 30000) { return until(`${type} in ${id}`, () => this.seen.slice(from).find(e => e.type === type && e.session_id === id), ms) }
  async turn(id: string, text: string, extra: any = {}, ms = 40000) {
    const from = this.seen.length
    await this.submit(id, text, extra)
    return (await this.event(id, 'message.complete', from, ms)).payload
  }
  /** What the pieces of an answer add up to. */
  streamed(id: string, from = 0) { return this.seen.slice(from).filter(e => e.type === 'message.delta' && e.session_id === id).map(e => e.payload.text).join('') }
  async mutate(id: string, operation: string, payload: any = {}) {
    const now = await this.request('session.resume', { session_id: id })
    return this.request('session.mutate', { session_id: id, request_id: randomUUID(), expected_revision: now.revision, expected_generation: now.execution_generation, operation, payload })
  }
  answer(prompt: any, choice: string) { return this.request('approval.respond', { session_id: prompt.session_id, execution_generation: prompt.execution_generation ?? prompt.payload.execution_generation, prompt_id: prompt.payload.prompt_id, choice }) }
}

/** Signs in as a program does that opens the page of the phone in a browser. */
export async function signIn(phone: import('./lab.mts').Phone, pick: (choices: string[], shown: string) => string = (_, shown) => shown) {
  const { createHash, randomBytes } = await import('node:crypto')
  const verifier = randomBytes(48).toString('base64url'), state = randomUUID()
  const query = new URLSearchParams({ redirect_uri: 'http://127.0.0.1:45671/callback', state, code_challenge: createHash('sha256').update(verifier).digest('base64url'), code_challenge_method: 'S256' })
  const from = phone.lines.length
  const page = await fetch(`${phone.base}/auth/native/authorize?${query}`), html = await page.text()
  check(page.ok, `sign-in page: ${page.status} ${html}`)
  const shown = html.match(/class="code"[^>]*>(\d\d)</)?.[1]
  check(shown, 'the page shows no number')
  const asked = await phone.next('sign_in', from)
  await phone.say(`sign-in ${pick(asked.choices, shown)}`, 'signed_in')
  const handle = new URL(page.url).searchParams.get('page')
  const step = await (await fetch(`${phone.base}/auth/native/wait?page=${handle}`)).json() as any
  const back = new URL(step.location)
  if (step.status !== 'approved') return { refused: back.searchParams.get('error') }
  check(back.searchParams.get('state') === state, 'another state came back')
  const tokens = await fetch(`${phone.base}/auth/native/token`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ code: back.searchParams.get('code'), code_verifier: verifier }) })
  check(tokens.ok, `token: ${tokens.status}`)
  return { login: tokens.headers.get('x-hermes-login-id'), ...await tokens.json() as { access_token: string; refresh_token: string } }
}
export { sleep }
