// The official terminal client in front of the phone.
import { check, clientHome, scenario, sleep, until } from './lab.mjs';
import { clearStage, setStage } from './stage.mjs';
import { Tui } from './terminal.mjs';

let phone;
let recorder;
let model;
let tui;

const open = async (name = 'tui', ...args) => {
  const client = new Tui(clientHome(name), [
    ...['--url', recorder.url, '--token', phone.token],
    ...args,
  ]);
  await client.waitFor(/\n (gateway )?connected|pairing required/i, { timeout: 90_000 });
  if (/pairing required/i.test(client.text)) {
    await phone.pair();
    await client.waitFor(/\n (gateway )?connected/, { timeout: 90_000 });
  }
  return client;
};
const asks = (method) => recorder.calls().filter((call) => call.method === method).length;

/** Sends a line that makes the agent ask for a permission. */
async function askPermission(what) {
  const from = phone.events.length;
  await tui.submit(`${what} [[tool terminal {"command":"rm -r ${what}"}]]`);
  await until('a request', () => phone.events.slice(from).some((event) => event.prompt_id));
  return from;
}

const answered = (from) => !tui.screen.includes('Severity:') && phone.events.length > from;

/** Moves to one answer of the open request, and gives it, twice when asked to. */
async function choose(label) {
  for (let i = 0; i < 4; i++) {
    if (new RegExp(`[→>❯] *${label}`).test(tui.screen)) break;
    await tui.type('\x1b[A');
  }
  await tui.type('\r');
  await sleep(500);
  if (tui.screen.includes('Press Enter again')) await tui.type('\r');
}

await scenario(
  'TUI',
  {
    async 'connects, empty chat'() {
      check(!tui.text.includes('error'), tui.screen);
    },
    async 'reply, streamed'() {
      await tui.submit('hello');
      await tui.waitFor('Mock reply to: hello');
      check(tui.count('\nMock reply to: hello') === 1, `Shown twice:\n${tui.screen}`);
    },
    async 'markdown and thinking'() {
      await tui.submit('[[markdown]]');
      await tui.waitFor("void main() => print('hi');");
      await tui.submit('[[reason]]');
      await tui.waitFor('The answer is 42.');
    },
    async 'text that repeats what was shown'() {
      await tui.submit('[[twice The sky is blue.]]');
      await tui.waitFor('And more.');
      await sleep(1500);
      const shown = tui.count('The sky is blue.');
      // The question, the first answer and the second one.
      check(shown === 3, `Shown ${shown} times:\n${tui.screen}`);
      check(tui.count('And more.') === 1, `The last answer is there twice:\n${tui.screen}`);
    },
    async 'permission: allowed on the phone'() {
      const from = await askPermission('one');
      await sleep(1500);
      const screen = tui.screen;
      await phone.approve('once', from);
      await tui.waitFor('Tool said:');
      return screen.split('\n').slice(-12).join(' / ').replace(/\s+/g, ' ').slice(0, 400);
    },
    async 'permission: allowed once in the terminal'() {
      const from = await askPermission('two');
      await tui.waitFor('plugin approval:');
      const { screen } = tui;
      // It starts on "Deny", above which are the others.
      await choose('Allow once');
      await until('an answer', () => answered(from));
      await tui.waitFor('allowed once');
      await tui.waitFor('Tool said:', { times: 2 });
      return screen.split('\n').slice(-22).join(' / ').replace(/\s+/g, ' ').slice(0, 700);
    },
    async 'permission: denied in the terminal'() {
      const from = await askPermission('three');
      await tui.waitFor('plugin approval:');
      await tui.type('\r');
      await tui.waitFor('plugin approval: denied');
      await until('an answer', () => answered(from));
    },
    async 'permission: always, in the terminal'() {
      await askPermission('four');
      await tui.waitFor('plugin approval:');
      await choose('Always allow');
      await tui.waitFor('always allowed');
      await tui.waitFor('Tool said:', { times: 4 });
      const before = tui.count('Tool said:');
      const from = phone.events.length;
      await tui.submit('[[tool terminal {"command":"rm -r four"}]]');
      await tui.waitFor('Tool said:', { times: before + 1 });
      check(!phone.events.slice(from).some((event) => event.prompt_id), 'It asked again.');
    },
    async 'stop'() {
      await tui.submit('[[slow]]');
      await tui.waitFor('word12');
      await tui.submit('/abort');
      await until('the end', () => /abort/i.test(tui.screen));
      const { length } = tui.text;
      await sleep(1500);
      check(!tui.text.includes('word60'), `It went on (${length}):\n${tui.screen}`);
    },
    async 'commands of the phone'() {
      await tui.submit('/status');
      await tui.waitFor(/mock-1/);
    },
    async 'model'() {
      await tui.submit('/model lab/mock-2');
      await until('sessions.patch', () => asks('sessions.patch'));
      await sleep(500);
      await tui.submit('after the change');
      await tui.waitFor('Mock reply to: after the change');
      check(model.requests.at(-1).model === 'mock-2', model.requests.at(-1).model);
    },
    async 'history after a new start, in the same chat'() {
      await tui.close();
      tui = await open();
      await tui.waitFor('Mock reply to: after the change');
      // The last line names the chat, which has this title.
      const shown = tui.text.split('| session main')[0];
      check(shown.split('Mock reply to: hello').length === 2, tui.text);
    },
    async 'a second client sees the same chat'() {
      const other = await open('tui-2');
      await other.waitFor('Mock reply to: after the change');
      await other.submit('from the other one');
      await tui.waitFor('Mock reply to: from the other one');
      await tui.waitFor('from the other one', { times: 2 });
      await other.close();
    },
    async 'compact'() {
      await tui.submit('/compact');
      await tui.waitFor(/compact/i);
      await sleep(3000);
      return tui.screen.split('\n').slice(-8).join(' / ').replace(/\s+/g, ' ');
    },
    async 'new chat'() {
      await tui.submit('/new');
      await until('sessions.create', () => asks('sessions.create') + asks('sessions.reset'));
      await sleep(1500);
      await tui.submit('fresh [[context]]');
      await tui.waitFor('I see 2 messages.');
    },
    async 'reset'() {
      await tui.submit('/reset');
      await sleep(2500);
      await tui.submit('clean [[context]]');
      await tui.waitFor('I see 2 messages.');
      check(!tui.text.includes('fresh'), 'The old chat is still there.');
    },
    async 'list of chats'() {
      await tui.submit('/sessions');
      await sleep(2500);
      const { screen } = tui;
      await tui.type('\x1b');
      check(/session/i.test(screen), screen);
      return screen.split('\n').slice(-14).join(' / ').replace(/\s+/g, ' ').slice(0, 500);
    },
    async 'agents'() {
      await tui.submit('/agents');
      await sleep(1500);
      const { screen } = tui;
      await tui.type('\x1b');
      check(screen.includes('default'), screen);
    },
    async 'question of the agent'() {
      const call = {
        questions: [{ question: 'Tea or coffee?', choices: ['Tea', 'Coffee'] }],
      };
      await tui.submit(`[[tool clarify ${JSON.stringify(call)}]]`);
      await tui.waitFor('Tea or coffee?', { times: 2 });
      await sleep(500);
      const { screen } = tui;
      await tui.type('\r');
      await sleep(400);
      if (!tui.text.includes('Tool said:')) await tui.type('\r');
      return screen.split('\n').slice(-14).join(' / ').replace(/\s+/g, ' ').slice(0, 500);
    },
    async 'restart of the phone'() {
      await phone.restart(1500);
      await until('it is back', () => /connected/.test(tui.screen.split('\n').slice(-6).join()), {
        timeout: 60_000,
      });
      await sleep(3000);
      await tui.submit('after the restart');
      await tui.waitFor('Mock reply to: after the restart');
    },
    async 'main as an alias'() {
      const other = await open('tui-3', '--session', 'agent:main:main');
      await other.waitFor('Mock reply to: after the change');
      await other.close();
    },
    async 'wrong key'() {
      const other = new Tui(clientHome('tui-4'), ['--url', recorder.url, '--token', 'wrong']);
      await other.waitFor(/token mismatch/);
      const text = other.text;
      await other.close();
      return text.split('\n').slice(-14).join(' / ').replace(/\s+/g, ' ').slice(0, 500);
    },
    async 'what the phone refused'() {
      return recorder.refusals().join(' | ');
    },
  },
  {
    async before(context) {
      await setStage(context, 'tui');
      ({ phone, recorder, model } = context);
      tui = await open();
      context.onFailure = async () => {
        if (tui && !tui.hasExited) await tui.type('\x1b');
      };
    },
    async after(context) {
      await tui?.close();
      await clearStage(context);
    },
  },
);
