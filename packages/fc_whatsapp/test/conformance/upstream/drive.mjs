// The client of upstream for record.dart, which moves it by lines on stdin. It says
// what happens in lines on stdout.
//
// Usage: node drive.mjs <port> <root key in hex> <qr|number>
// UPSTREAM is the address of the directory lib of the npm package baileys.
import { createInterface } from 'node:readline';
const lib = process.env.UPSTREAM;
const { WA_CERT_DETAILS } = await import(lib + 'Defaults/index.js');
const { makeWASocket, initAuthCreds, generateWAMessageContent, generateWAMessageFromContent } = await import(lib + 'index.js');
const [port, root, way] = process.argv.slice(2);
WA_CERT_DETAILS.PUBLIC_KEY = Buffer.from(root, 'hex');
const quiet = { level: 'silent', child: () => quiet };
for (const name of ['trace', 'debug', 'info', 'warn', 'error', 'fatal']) {
  quiet[name] = process.env.LOUD ? (a, b) => process.stderr.write(`${name} ${b ?? ''} ${JSON.stringify(a, (k, v) => v instanceof Error ? v.stack : v)?.slice(0, 600)}\n`) : () => {};
}
const say = (event, data = {}) =>
  process.stdout.write(JSON.stringify({ event, ...data }, (k, v) =>
    v?.type === 'Buffer' ? 'hex:' + Buffer.from(v.data).toString('hex')
    : v instanceof Uint8Array ? 'hex:' + Buffer.from(v).toString('hex') : v) + '\n');
const creds = initAuthCreds();
const kept = {};
const keys = {
  get: (type, ids) => Object.fromEntries(ids.flatMap((id) => kept[type]?.[id] ? [[id, kept[type][id]]] : [])),
  set: (data) => {
    for (const type in data) for (const id in data[type]) {
      (kept[type] ??= {});
      if (data[type][id]) kept[type][id] = data[type][id]; else delete kept[type][id];
    }
  },
};
const history = {};
let sock;
let asked = false;
let isOpen = false;
function connect() {
  sock = makeWASocket({
    auth: { creds, keys },
    waWebSocketUrl: `ws://127.0.0.1:${port}/ws/chat`,
    logger: quiet,
    markOnlineOnConnect: false,
    getMessage: async (key) => history[key.id],
  });
  sock.ev.on('creds.update', (update) => Object.assign(creds, update));
  sock.ev.on('connection.update', async (update) => {
    if (update.qr) {
      if (way === 'qr') say('qr', { text: update.qr });
      else if (!asked) {
        asked = true;
        say('code', { code: await sock.requestPairingCode(way) });
      }
    }
    if (update.connection === 'open') {
      isOpen = true;
      say('open', { me: creds.me });
    }
    if (update.connection === 'close') {
      const code = update.lastDisconnect?.error?.output?.statusCode;
      say('close', { code });
      // The server ends the connection over which a device was linked.
      if (!isOpen) connect();
    }
  });
  sock.ev.on('messages.upsert', ({ messages, type }) => {
    for (const m of messages) say('message', { type, key: m.key, message: m.message, name: m.pushName, stub: m.messageStubParameters });
  });
  sock.ev.on('messages.update', (updates) => say('updates', { updates }));
  sock.ev.on('message-receipt.update', (updates) => say('receipts', { updates }));
  sock.ev.on('presence.update', (update) => say('presence', { update }));
}
connect();
for await (const line of createInterface({ input: process.stdin })) {
  const { id, method, args } = JSON.parse(line, (k, v) =>
    typeof v === 'string' && v.startsWith('hex:') ? Buffer.from(v.slice(4), 'hex') : v);
  if (method === 'end') process.exit(0);
  // The servers of files are not part of this.
  if (method === 'sendFile') {
    const [jid, file] = args;
    const upload = async () => ({ mediaUrl: 'https://mmg.whatsapp.net/v/t62', directPath: '/v/t62' });
    const content = await generateWAMessageContent(file, { upload, jid, logger: quiet });
    const { key, message } = generateWAMessageFromContent(jid, content, { userJid: creds.me.id });
    history[key.id] = message;
    await sock.relayMessage(jid, message, { messageId: key.id });
    say('done', { id });
    continue;
  }
  // Loses what it knows, as a damaged device does.
  if (method === 'forget') {
    const [type, whose] = args;
    for (const name in kept[type]) if (name.includes(whose)) delete kept[type][name];
    say('done', { id });
    continue;
  }
  try {
    const result = await sock[method](...args);
    if (result?.key?.id && result.message) history[result.key.id] = result.message;
    say('done', { id, result });
  } catch (error) {
    say('failed', { id, error: String(error?.stack ?? error) });
  }
}
