// The official command line, one program per command, as in a script.
import fs from 'node:fs';
import { check, clientHome, jsonIn, openclaw, scenario, sleep, until, work } from './lab.mjs';
import { clearStage, setStage } from './stage.mjs';
import { Tui } from './terminal.mjs';

let env;
let phone;
let recorder;

/** Requests for more rights that came after the first approval. */
const asked = [];

async function run(...args) {
  let result = await openclaw(env, args);
  while (result.code !== 0 && result.all.includes('pairing required')) {
    const { reason, scopes } = await phone.pair();
    asked.push(`${args.slice(0, 2).join(' ')}: ${reason} ${scopes.join('+')}`);
    result = await openclaw(env, args);
  }
  check(result.code === 0, `openclaw ${args.join(' ')} ended with ${result.code}: ${result.all}`);
  return result.out;
}
const shows = (text, ...words) =>
  words.forEach((word) => check(text.includes(word), `${word} is missing in: ${text}`));
const call = async (method, params = {}) =>
  jsonIn(await run('gateway', 'call', method, '--params', JSON.stringify(params), '--json'));

/** A turn that needs a permission: the owner answers on the phone. */
async function permission(choice) {
  const from = phone.events.length;
  const [out] = await Promise.all([
    openclaw(env, ['agent', '-m', '[[tool terminal {"command":"rm -r gone-already"}]]']),
    phone.approve(choice, from),
  ]);
  return out;
}

await scenario(
  'CLI',
  {
    async 'before pairing'() {
      const { code, all } = await openclaw(env, ['health']);
      check(code !== 0 && all.includes('openclaw tui'), all);
      return all.replace(/\s+/g, ' ').trim();
    },
    async 'pairing by request'() {
      const first = new Tui(env, []);
      await first.waitFor(/pairing required/i);
      await sleep(1000);
      const { screen } = first;
      const { role, reason } = await phone.pair();
      check(role === 'operator' && reason === 'not-paired', `${role} ${reason}`);
      await first.close();
      shows(await run('health'), 'Agents: default (default)');
      return screen.replace(/\s+/g, ' ').trim().slice(0, 900);
    },
    async health() {
      shows(await run('health'), 'Agents: default (default)');
      shows(await run('gateway', 'health'), 'OK');
      const health = await call('health');
      check(health.ok === true, JSON.stringify(health).slice(0, 200));
    },
    async status() {
      shows(await run('status'), 'reachable', 'remote');
    },
    async 'gateway probe'() {
      shows(await run('gateway', 'probe'), 'Reachable: yes', 'Connect: ok');
    },
    async 'commands of docs/connect.md'() {
      const to = ['--url', recorder.url, '--token', phone.token];
      const { code, all } = await openclaw(env, ['gateway', 'call', 'health', ...to]);
      check(code === 0 && all.includes('"ok": true'), all);
    },
    async 'agent: reply'() {
      shows(await run('agent', '-m', 'hello'), 'Mock reply to: hello');
      const json = jsonIn(await run('agent', '-m', 'again', '--json'));
      check(json.result.payloads[0].text === 'Mock reply to: again', JSON.stringify(json));
    },
    async 'agent: main is the default agent'() {
      await run('agent', '--agent', 'main', '-m', 'to main');
      const { sessions } = await call('sessions.list');
      check(
        sessions.every((session) => session.agentId === 'default'),
        JSON.stringify(sessions).slice(0, 400),
      );
    },
    async 'agent: chat by key'() {
      const key = 'agent:main:lab';
      await run('agent', '--session-key', key, '-m', 'my colour is blue');
      shows(await run('agent', '--session-key', key, '-m', '[[context]]'), 'I see 4 messages');
    },
    async 'agent: chat by id'() {
      const own = ['agent', '--session-id', 'build-7', '-m'];
      await run(...own, 'first');
      shows(await run(...own, '[[context]]'), 'I see 4 messages');
      const { sessions } = await call('sessions.list');
      const known = sessions.find((session) => session.key.endsWith(':lab'));
      shows(await run('agent', '--session-id', known.sessionId, '-m', '[[context]]'), 'I see 6');
    },
    async 'agent: another model'() {
      const json = jsonIn(await run('agent', '--model', 'lab/mock-2', '-m', 'x', '--json'));
      check(json.result.meta.agentMeta.model === 'mock-2', JSON.stringify(json));
    },
    async 'agent: a failure is one'() {
      const { code, all } = await openclaw(env, ['agent', '-m', '[[status 400]]']);
      check(code === 1 && all.includes('mock error 400'), `${code} ${all}`);
    },
    async 'agent: permission allowed on the phone'() {
      const { code, all } = await permission('once');
      check(code === 0 && all.includes('Tool said'), all);
    },
    async 'agent: permission denied on the phone'() {
      const { code, all } = await permission('deny');
      check(code === 0 && all.includes('Tool said') && /denied|not allow/i.test(all), all);
    },
    // The command `sessions force-kill` is not in a release yet.
    async 'a chat is stopped for good'() {
      const key = 'agent:default:kill';
      const turn = openclaw(env, ['agent', '--session-key', key, '-m', '[[slow]]']);
      const kill = () => openclaw(env, killing);
      const killing = ['gateway', 'call', 'sessions.forceKill', '--params', `{"key":"${key}"}`];
      let last;
      await until('the chat is stopped', async () => {
        last = await kill();
        return last.code === 0;
      });
      check(last.all.includes('"runsStopped": 1'), last.all);
      const { all } = await turn;
      check(!all.includes('word300'), all);
      last = await kill();
      check(last.code !== 0 && last.all.includes('is running on this Gateway'), last.all);
    },
    async 'models list'() {
      shows(await run('models', 'list'), 'lab/mock-1', 'default');
      const json = jsonIn(await run('models', 'list', '--json'));
      check(json.models[0].available === true, JSON.stringify(json));
    },
    async cron() {
      await run(
        ...['cron', 'add', '--name', 'Lab job', '--every', '1h', '--message', 'do it'],
        '--no-deliver',
      );
      const { jobs } = jsonIn(await run('cron', 'list', '--json'));
      check(jobs.length === 1 && jobs[0].name === 'Lab job', JSON.stringify(jobs));
      const { id } = jobs[0];
      shows(await run('cron', 'list'), 'Lab job');
      await run('cron', 'show', id);
      await run('cron', 'run', id);
      shows(await run('cron', 'runs', '--id', id), 'Mock reply to');
      await run('cron', 'edit', id, '--name', 'New name');
      await run('cron', 'disable', id);
      const { jobs: now } = jsonIn(await run('cron', 'list', '--all', '--json'));
      check(now[0].name === 'New name' && now[0].enabled === false, JSON.stringify(now));
      await run('cron', 'enable', id);
      await run('cron', 'status');
      await run('cron', 'rm', id);
      shows(await run('cron', 'list'), 'No automations');
    },
    async 'cron: daily in a time zone, once'() {
      await run('cron', 'add', '0 7 * * *', 'Good morning', '--name', 'Daily', '--tz', 'Europe/Madrid');
      await run('cron', 'add', '--name', 'Once', '--at', '20m', '--message', 'Tea');
      const { jobs } = jsonIn(await run('cron', 'list', '--json'));
      const daily = jobs.find((job) => job.name === 'Daily').schedule;
      check(daily.tz === 'Europe/Madrid' && daily.expr === '0 7 * * *', JSON.stringify(daily));
      check(jobs.find((job) => job.name === 'Once').schedule.kind === 'at', JSON.stringify(jobs));
    },
    async 'sessions: compact, archive, delete'() {
      const key = 'agent:default:lab';
      await run('sessions', 'compact', key);
      await run('sessions', 'archive', key);
      await run('sessions', 'delete', key, '--yes');
      const { sessions } = await call('sessions.list');
      check(!sessions.some((session) => session.key === key), 'The chat is still there');
    },
    async 'a long chat is shortened'() {
      const long = 'lorem ipsum dolor sit amet '.repeat(150);
      for (let part = 1; part <= 14; part++) await run('agent', '-m', `part ${part} ${long}`);
      const key = 'agent:default:main';
      const done = await call('sessions.compact', { key });
      check(done.ok && done.compacted, JSON.stringify(done).slice(0, 300));
      const { messages } = await call('chat.history', { sessionKey: key, limit: 100 });
      const marks = messages.filter((message) => message.__openclaw?.kind === 'compaction');
      check(marks.length === 1, `${marks.length} summaries`);
      shows(await run('agent', '-m', 'after it'), 'Mock reply to: after it');
      return JSON.stringify(done).slice(0, 200);
    },
    async 'nodes and devices'() {
      shows(await run('nodes', 'status'), 'Known: 0');
      shows(await run('nodes', 'pending'), 'No pending');
      await run('devices', 'list');
    },
    async 'skills, channels, presence'() {
      shows(await run('skills', 'list'), 'daily-brief');
      shows(await run('channels', 'status'), 'Telegram');
      shows(await run('system', 'presence'), 'gateway');
    },
    async 'approvals get --gateway'() {
      // The rules of the phone are set on the phone.
      const { code, all } = await openclaw(env, ['approvals', 'get', '--gateway']);
      check(code === 1 && all.includes('set in FlutterClaw on the phone'), all);
      return 'not offered, and says so';
    },
    async 'config get'() {
      shows(await run('config', 'get', 'gateway'), 'remote');
      const config = await call('config.get');
      check(config.hash && config.config, JSON.stringify(config).slice(0, 300));
    },
    async 'qr --remote'() {
      const { setupCode } = jsonIn(await run('qr', '--remote', '--json'));
      check(setupCode, 'no code');
    },
    async 'wrong key'() {
      const wrong = clientHome('cli-wrong', { url: recorder.url, token: 'wrong' });
      const { code, all } = await openclaw(wrong, ['gateway', 'call', 'health']);
      check(code !== 0 && all.includes('token mismatch'), all);
    },
    async 'more rights asked for later'() {
      return asked.join(' | ');
    },
    async 'what the phone refused'() {
      return recorder.refusals().join(' | ');
    },
  },
  {
    async before(context) {
      await setStage(context, 'cli');
      fs.rmSync(`${work}/clients`, { recursive: true, force: true });
      ({ phone, recorder } = context);
      env = clientHome('cli', { url: recorder.url, token: phone.token });
    },
    after: clearStage,
  },
);
