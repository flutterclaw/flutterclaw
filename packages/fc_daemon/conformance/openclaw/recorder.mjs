// Stands between a client and a gateway and keeps every frame, so that a
// scenario can ask what was refused.
import fs from 'node:fs';
import { address, requirePackage, work } from './lab.mjs';

const { WebSocket, WebSocketServer } = requirePackage('ws');
const sendable = (code) => (code >= 1000 && ![1005, 1006, 1015].includes(code) ? code : 1000);

/** What was asked in [frames], and how it was answered. */
export function callsIn(frames) {
  const asked = new Map();
  const calls = [];
  for (const { connection, from, frame } of frames) {
    const key = `${connection}:${frame?.id}`;
    if (from === 'client' && frame?.type === 'req') {
      const call = { method: frame.method, params: frame.params };
      asked.set(key, call);
      calls.push(call);
    } else if (from === 'gateway' && frame?.type === 'res' && asked.has(key)) {
      const call = asked.get(key);
      call.ok = frame.ok;
      call.error = frame.error;
      call.payload = frame.payload;
    }
  }
  return calls;
}

/** Distinct refusals, as `method: message`. */
export const refusalsIn = (frames) => [
  ...new Set(
    callsIn(frames)
      .filter((call) => call.ok === false)
      .map((call) => `${call.method}: ${call.error?.message}`),
  ),
];

export async function startRecorder(upstream, name) {
  const frames = [];
  const file = fs.createWriteStream(`${work}/${name}.frames.jsonl`);
  const sockets = new Set();
  let count = 0;
  const server = new WebSocketServer({ port: 0, host: address, maxPayload: 64 << 20 });
  server.on('connection', (client, request) => {
    const connection = ++count;
    const { origin, 'user-agent': agent } = request.headers;
    const gateway = new WebSocket(`${upstream}${request.url === '/' ? '' : request.url}`, {
      headers: { ...(origin && { origin }), ...(agent && { 'user-agent': agent }) },
      maxPayload: 64 << 20,
    });
    sockets.add(client).add(gateway);
    const waiting = [];
    const keep = (from, data, isBinary) => {
      const frame = isBinary ? undefined : JSON.parse(String(data));
      const line = { at: Date.now(), connection, from, frame };
      frames.push(line);
      if (file.writable) file.write(`${JSON.stringify(line)}\n`);
    };
    client.on('message', (data, binary) => {
      keep('client', data, binary);
      gateway.readyState === WebSocket.OPEN
        ? gateway.send(data, { binary })
        : waiting.push([data, binary]);
    });
    gateway.on('open', () => waiting.forEach(([data, binary]) => gateway.send(data, { binary })));
    gateway.on('message', (data, binary) => {
      keep('gateway', data, binary);
      client.send(data, { binary });
    });
    gateway.on('error', () => client.terminate());
    gateway.on('close', (code, reason) => {
      const line = { at: Date.now(), connection, from: 'gateway', close: code, reason: `${reason}` };
      frames.push(line);
      if (file.writable) file.write(`${JSON.stringify(line)}\n`);
      client.close(sendable(code), reason);
    });
    client.on('error', () => gateway.terminate());
    client.on('close', (code, reason) => gateway.close(sendable(code), reason));
  });
  await new Promise((done) => server.once('listening', done));
  return {
    frames,
    url: `ws://${address}:${server.address().port}`,
    calls: () => callsIn(frames),
    refusals: () => refusalsIn(frames),
    close() {
      sockets.forEach((socket) => socket.terminate());
      server.close();
      file.end();
    },
  };
}
