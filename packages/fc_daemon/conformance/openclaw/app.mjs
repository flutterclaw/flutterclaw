// A phone or tablet as the official apps are, as far as the gateway can tell:
// their connection code, names and commands, with canned answers of a camera.
import crypto from 'node:crypto';
import { packageRoot, sleep, until } from './lab.mjs';

const { GatewayClient } = await import(`${packageRoot}/dist/plugin-sdk/gateway-runtime.js`);

const picture =
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';

const devices = {
  android: {
    clientName: 'openclaw-android',
    platform: 'android',
    deviceFamily: 'Android',
    modelIdentifier: 'Google Pixel 10',
  },
  ios: {
    clientName: 'openclaw-ios',
    platform: 'iOS 26.1.0',
    deviceFamily: 'iPhone',
    modelIdentifier: 'iPhone17,1',
  },
};

const commands = {
  'camera.list': () => ({
    devices: [{ id: '0', name: 'Back Camera', position: 'back', deviceType: 'wide' }],
  }),
  'camera.snap': () => ({ format: 'png', base64: picture, width: 1, height: 1 }),
  'location.get': () => ({
    lat: 48.2,
    lon: 16.37,
    accuracyMeters: 12,
    timestamp: new Date().toISOString(),
    isPrecise: true,
  }),
  'device.info': () => ({ deviceName: 'Official app', systemName: 'Android', systemVersion: '16' }),
  'device.status': () => ({ battery: { level: 0.82, state: 'charging' } }),
  'calendar.events': () => ({
    events: [{ identifier: 'e1', title: 'Standup', startISO: '2026-12-27T09:00:00Z' }],
  }),
  'contacts.search': () => ({ contacts: [{ identifier: 'c1', displayName: 'Ada Example' }] }),
  'system.notify': () => ({}),
};

/** The gateway address and the one-time credential in a setup code. */
export const readSetupCode = (code) => JSON.parse(Buffer.from(code, 'base64url').toString());

export class App {
  constructor(kind = 'android', { name = `Official ${kind}` } = {}) {
    const { publicKey, privateKey } = crypto.generateKeyPairSync('ed25519');
    const raw = publicKey.export({ type: 'spki', format: 'der' }).subarray(-32);
    this.kind = kind;
    this.name = name;
    this.identity = {
      deviceId: crypto.createHash('sha256').update(raw).digest('hex'),
      publicKeyPem: publicKey.export({ type: 'spki', format: 'pem' }),
      privateKeyPem: privateKey.export({ type: 'pkcs8', format: 'pem' }),
    };
    /** Device tokens by role, which the app keeps in its keychain. */
    this.tokens = {};
    this.invoked = [];
    this.connections = [];
  }

  /** Connects once in `role`. Answers with the greeting or the refusal. */
  async connect(url, role, auth = {}, options = {}) {
    const isNode = role === 'node';
    const connection = { role, events: [] };
    const settled = new Promise((done) => {
      connection.client = new GatewayClient({
        url,
        ...auth,
        ...devices[this.kind],
        clientDisplayName: this.name,
        clientVersion: '2026.12.21',
        mode: isNode ? 'node' : 'ui',
        role,
        scopes: isNode
          ? []
          : ['operator.read', 'operator.write', 'operator.approvals', 'operator.questions'],
        caps: isNode ? ['camera', 'location', 'device', 'calendar', 'contacts'] : ['tool-events'],
        ...(isNode && { commands: Object.keys(commands), permissions: { camera: true } }),
        deviceIdentity: this.identity,
        minProtocol: 3,
        maxProtocol: 4,
        // Tokens stay here and not in the home of whoever runs this.
        hostDeps: {
          loadDeviceAuthToken: ({ role: of }) => this.tokens[of] ?? null,
          storeDeviceAuthToken: ({ role: of, token, scopes = [] }) =>
            (this.tokens[of] = { token, role: of, scopes, updatedAtMs: Date.now() }),
          clearDeviceAuthToken: ({ role: of }) => delete this.tokens[of],
        },
        onEvent: (event) => {
          connection.events.push(event);
          if (event.event === 'node.invoke.request') void this.#answer(connection, event.payload);
        },
        onHelloOk: (hello) => {
          connection.hellos = (connection.hellos ?? 0) + 1;
          for (const token of [hello.auth, ...(hello.auth?.deviceTokens ?? [])]) {
            if (token?.deviceToken) {
              this.tokens[token.role] = { ...token, token: token.deviceToken };
            }
          }
          done({ hello });
        },
        onConnectError: (error) => done({ error }),
        onClose: (code, reason) => (connection.closed = { code, reason }),
        ...options,
      });
    });
    this.connections.push(connection);
    connection.client.start();
    const result = await Promise.race([settled, sleep(15_000).then(() => ({ error: 'silence' }))]);
    return Object.assign(connection, result);
  }

  async #answer(connection, { id, nodeId, command }) {
    this.invoked.push(command);
    const run = this.isInBackground && command.startsWith('camera.') ? null : commands[command];
    const error = this.isInBackground
      ? { code: 'NODE_BACKGROUND_UNAVAILABLE', message: 'NODE_BACKGROUND_UNAVAILABLE: open the app' }
      : { code: 'INVALID_REQUEST', message: 'INVALID_REQUEST: unknown command' };
    await connection.client.request('node.invoke.result', {
      ...{ id, nodeId, ok: Boolean(run) },
      ...(run ? { payloadJSON: JSON.stringify(run()) } : { error }),
    });
  }

  /** Until `connection` was greeted that many times. */
  greeted = (connection, times, timeout = 60_000) =>
    until(`greeted ${times} times`, () => connection.hellos >= times, { timeout });

  async close() {
    for (const { client } of this.connections) await client.stopAndWait?.().catch(() => {});
  }
}
