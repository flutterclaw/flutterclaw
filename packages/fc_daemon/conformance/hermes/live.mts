// The other way round: the phone as a client of a real Hermes gateway. Runs
// packages/fc_hermes/live, which holds the scenarios.
import { appendFileSync, chmodSync, mkdirSync, symlinkSync, writeFileSync } from 'node:fs'
import { HERE, HERMES, OUT, check, finish, hermesHome, run, scenario, start, startModel, until } from './lab.mts'

const lab = `${OUT}/live`, dart = process.env.DART!
for (const folder of ['bin', 'logs', 'work', 'device']) mkdirSync(`${lab}/${folder}`, { recursive: true })
const config = (port: number, more: string) => `model: {provider: custom:mock, default: mock-1}
providers: {mock: {name: Mock, base_url: "http://127.0.0.1:18999/v1", api_key: none, transport: chat_completions, default_model: mock-1, discover_models: false, models: {mock-1: {context_length: 200000}, mock-2-reasoning: {context_length: 200000}}}}
webapp: {enabled: true, host: ${port === 9120 ? '127.0.0.1' : '0.0.0.0'}, port: ${port}}
approvals: {mode: manual, timeout: 120}
terminal: {backend: local, cwd: ${lab}/work}
updates: {check: false}
telemetry: {shared_metrics: {enabled: false, send: false, offer_version: 2}}
${more}`
const homes = {
  home: hermesHome('live', config(9120, 'plugins: {enabled: [hermes-mobile-app-connector], disabled: [google, qqbot, weixin]}\n')),
  'home-auth': hermesHome('live-auth', config(9121, 'plugins: {enabled: [], disabled: [google, hermes-mobile-app-connector, qqbot, weixin]}\n')),
}
for (const [name, env] of Object.entries(homes)) symlinkSync(env.HERMES_HOME, `${lab}/${name}`)
// The scenarios restart the gateway with this.
writeFileSync(`${lab}/bin/lab.sh`, `#!/bin/bash
pid=${lab}/logs/gateway-home.pid
case $1 in
  gw-stop) kill "$(cat $pid)" 2>/dev/null; for i in {1..60}; do kill -0 "$(cat $pid)" 2>/dev/null || exit 0; sleep 0.5; done; kill -9 "$(cat $pid)";;
  gw-start) cd ${HERMES}; ${Object.entries(homes.home).map(([k, v]) => `${k}='${v}'`).join(' ')} setsid hermes gateway run -v --no-supervise >> ${OUT}/live.log 2>&1 < /dev/null &
    echo $! > $pid; for i in {1..180}; do curl -fs -o /dev/null http://127.0.0.1:9120/api/status && exit 0; sleep 0.5; done; exit 1;;
esac
`); chmodSync(`${lab}/bin/lab.sh`, 0o755)
const order = (what: string) => run([`${lab}/bin/lab.sh`, what], { ms: 100000 })

await startModel()
check((await order('gw-start')).code === 0, 'Hermes does not start')
const password = await run(['hermes', 'webapp', 'password', '--username', 'lab'], { env: homes['home-auth'], input: 'lab-password-12345\nlab-password-12345\n' })
start(['hermes', 'gateway', 'run', '-v', '--no-supervise'], { log: 'live-auth.log', env: homes['home-auth'], cwd: HERMES })
await until('the second Hermes starts', async () => (await fetch('http://127.0.0.1:9121/api/status').catch(() => null))?.ok, 90000).catch(e => { throw new Error(`${e.message} ${password.text}`) })
for (const program of ['chat', 'sign_in', 'device', 'reconnect']) {
  const { text } = await run([dart, 'run', `live/${program}.dart`], { cwd: `${HERE}/../../../fc_hermes`, env: { HERMES_LAB: lab }, ms: 900000 })
  appendFileSync(`${OUT}/live-${program}.txt`, text)
  const lines = text.split('\n').filter(line => /^(PASS|FAIL) /.test(line)); check(lines.length, text.slice(-600))
  for (const line of lines) await scenario('FlutterClaw as a client', `${program}: ${line.slice(6).split(/[ :]/)[0]}`, async () => check(line.startsWith('PASS'), line))
}
await order('gw-stop'); finish()
