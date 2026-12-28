// A model that does what the last message of the user says.
//
//   [[text X]]            answers X
//   [[tool NAME {json}]]  calls the tool, then answers "Tool said: ..."
//   [[json:NAME {json}]]  the same, as the live scripts of fc_openclaw write it
//   [[approve]]           a command of the reference that needs a yes
//   [[say X]] before a tool: text that comes in the same answer as the call
//   [[twice X]]           says X, calls a harmless tool, says "X And more."
//   [[slow]]              300 words, 100 ms apart
//   [[reason]]            thinks first
//   [[markdown]]          heading, list, code and table
//   [[pictures]]          answers how many pictures it was sent
//   [[context]]           answers how many messages it was sent
//   [[status 500]]        fails
//   anything else         "Mock reply to: <last line>"
import http from 'node:http';
import { sleep } from './lab.mjs';

const markdown =
  "# Title\n\nSome **bold** and `code`.\n\n- one\n- two\n\n```dart\nvoid main() => print('hi');\n```\n\n" +
  '| a | b |\n|---|---|\n| 1 | 2 |\n';

const textOf = (content) =>
  typeof content === 'string'
    ? content
    : (content ?? []).map((part) => part.text ?? '').join('\n');

/** What the user wrote, without what the reference adds to it by itself. */
const askedIn = (message) =>
  textOf(message?.content)
    .replace(/^OpenClaw runtime context:$.*?^End OpenClaw runtime context\.$/gms, '')
    .trim();

function plan(messages) {
  const last = messages.findLastIndex((message) => message.role === 'user' && askedIn(message));
  const asked = askedIn(messages[last]);
  const after = messages.slice(last + 1);
  const round = after.filter((message) => message.role === 'assistant').length;
  const result = after.findLast((message) => message.role === 'tool');
  const twice = asked.match(/\[\[twice (.+?)\]\]/s)?.[1];
  if (twice) {
    return round === 0
      ? { text: twice, tool: ['todo', {}] }
      : { text: `${twice} And more.` };
  }
  const command = '[[tool exec {"command":"touch approved.txt && echo approved-ran"}]]';
  const call = asked
    .replace('[[approve]]', command)
    .match(/\[\[(?:tool |json:)([\w.-]+)\s*(\{.*?\})?\]\]/s);
  if (call && round === 0) {
    const say = asked.match(/\[\[say (.+?)\]\]/s)?.[1] ?? '';
    try {
      return { text: say, tool: [call[1], JSON.parse(call[2] ?? '{}')] };
    } catch {
      // Quoted in a question about the chat, such as for its title.
    }
  }
  if (result) return { text: `Tool said: ${textOf(result.content).slice(0, 3000)}` };
  const status = asked.match(/\[\[status (\d+)\]\]/)?.[1];
  if (status) return { status: Number(status) };
  const given = asked.match(/\[\[text (.+?)\]\]/s)?.[1];
  if (given) return { text: given };
  if (asked.includes('[[slow]]')) {
    return { text: Array.from({ length: 300 }, (_, i) => `word${i + 1}`).join(' '), gap: 100 };
  }
  if (asked.includes('[[reason]]')) {
    return { reasoning: 'First I weigh the options. Then I pick one.', text: 'The answer is 42.' };
  }
  if (asked.includes('[[markdown]]')) return { text: markdown };
  if (asked.includes('[[context]]')) return { text: `I see ${messages.length} messages.` };
  if (asked.includes('[[pictures]]')) {
    const parts = messages.flatMap((message) =>
      Array.isArray(message.content) ? message.content : [],
    );
    return { text: `I see ${parts.filter((part) => part.type === 'image_url').length} picture(s).` };
  }
  return { text: `Mock reply to: ${asked.trim().split('\n').at(-1).slice(0, 300)}` };
}

export async function startMockModel() {
  const requests = [];
  const server = http.createServer(async (request, response) => {
    let raw = '';
    for await (const chunk of request) raw += chunk;
    const json = (status, value) =>
      response.writeHead(status, { 'content-type': 'application/json' }).end(JSON.stringify(value));
    if (request.method === 'GET') {
      const architecture = { input_modalities: ['text', 'image'] };
      const data = ['mock-1', 'mock-2'].map((id) => ({ id, object: 'model', architecture }));
      return json(200, { object: 'list', data });
    }
    const body = JSON.parse(raw);
    requests.push(body);
    const step = plan(body.messages);
    if (step.status) return json(step.status, { error: { message: `mock error ${step.status}` } });
    const call = step.tool && {
      id: `call_${requests.length}`,
      type: 'function',
      function: { name: step.tool[0], arguments: JSON.stringify(step.tool[1]) },
    };
    const reason = call ? 'tool_calls' : 'stop';
    const usage = { prompt_tokens: Math.ceil(raw.length / 4), completion_tokens: 20 };
    usage.total_tokens = usage.prompt_tokens + usage.completion_tokens;
    const base = { id: `mock-${requests.length}`, created: 0, model: body.model };
    if (!body.stream) {
      const message = { role: 'assistant', content: step.text, ...(call && { tool_calls: [call] }) };
      const choices = [{ index: 0, message, finish_reason: reason }];
      return json(200, { ...base, object: 'chat.completion', choices, usage });
    }
    response.writeHead(200, { 'content-type': 'text/event-stream' });
    const send = (delta, finish_reason = null) =>
      response.write(
        `data: ${JSON.stringify({ ...base, object: 'chat.completion.chunk', choices: [{ index: 0, delta, finish_reason }] })}\n\n`,
      );
    const words = async (text, field) => {
      for (const word of (text ?? '').match(/\S+\s*|\s+/g) ?? []) {
        if (response.destroyed) return;
        send({ [field]: word });
        await sleep(step.gap ?? 10);
      }
    };
    send({ role: 'assistant', content: '' });
    await words(step.reasoning, 'reasoning_content');
    await words(step.text, 'content');
    if (call) send({ tool_calls: [{ index: 0, ...call }] });
    send({}, reason);
    response.write(`data: ${JSON.stringify({ ...base, choices: [], usage })}\n\n`);
    response.end('data: [DONE]\n\n');
  });
  await new Promise((done) => server.listen(0, '127.0.0.1', done));
  return {
    url: `http://127.0.0.1:${server.address().port}/v1`,
    requests,
    close: () => server.closeAllConnections() ?? server.close(),
  };
}
