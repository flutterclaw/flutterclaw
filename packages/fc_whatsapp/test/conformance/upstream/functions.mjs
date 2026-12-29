// Writes what functions of upstream give for fixed input to the file it is given.
//
// UPSTREAM is the address of the directory lib of the npm package baileys.
import { readFileSync, writeFileSync } from 'node:fs';
const lib = process.env.UPSTREAM;
const { generateLoginNode, generateRegistrationNode, encryptedStream, proto } = await import(lib + 'index.js');
const { DEFAULT_CONNECTION_CONFIG, MEDIA_PATH_MAP } = await import(lib + 'Defaults/index.js');
const hex = (b) => Buffer.from(b).toString('hex');
const count = (n, from = 0, step = 7) => Buffer.from(Array.from({ length: n }, (_, i) => (from + i * step) & 255));
const config = { ...DEFAULT_CONNECTION_CONFIG, version: [2, 3000, 1060042243], syncFullHistory: false };
const payload = (p) => hex(proto.ClientPayload.encode(p).finish());
const registration = generateRegistrationNode({
  registrationId: 0x1234,
  signedPreKey: { keyId: 7, keyPair: { public: count(32, 1) }, signature: count(64, 2) },
  signedIdentityKey: { public: count(32, 3) },
}, config);
const files = [];
for (const kind of ['image', 'video', 'audio', 'ptt', 'document', 'sticker']) {
  for (const length of kind === 'image' ? [0, 1, 15, 16, 17, 300000] : [100]) {
    const content = count(length, 5, 13);
    const made = await encryptedStream(content, kind, { mediaKey: count(32, 9, 3) });
    const bytes = readFileSync(made.encFilePath);
    files.push({
      kind, length, path: MEDIA_PATH_MAP[kind === 'ptt' ? 'audio' : kind],
      hash: hex(made.fileSha256), encryptedHash: hex(made.fileEncSha256),
      ...(bytes.length <= 1000 ? { encrypted: hex(bytes) } : { encryptedLength: bytes.length }),
    });
  }
}
writeFileSync(process.argv[2], JSON.stringify({
  about: 'Made with the functions of baileys 7.3.1 and fixed input',
  login: payload(generateLoginNode('12025550101:3@s.whatsapp.net', config)),
  loginWithName: payload(generateLoginNode('12025550101:3@s.whatsapp.net', { ...config, pushName: 'Eva' })),
  registration: payload(registration),
  files,
}, null, 1) + '\n');
