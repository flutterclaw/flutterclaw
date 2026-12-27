import 'package:cryptography/cryptography.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart';
import 'package:test/test.dart';

const _operatorScopes = [
  'operator.admin',
  'operator.read',
  'operator.write',
  'operator.approvals',
  'operator.questions',
  'operator.pairing',
];

void main() {
  final seed = List.generate(32, (i) => i);

  group('signature', () {
    test('matches one that a real gateway accepted', () async {
      const fields = SignedConnect(
        deviceId:
            'eb5a2bbb31cd1010a95c35a05ad2dbae'
            'e4f74016a9f73699e6e653ee3b03842e',
        clientId: 'gateway-client',
        clientMode: 'ui',
        role: 'operator',
        scopes: _operatorScopes,
        signedAtMs: 1798326937401,
        token: 'lab-shared-token-0123456789abcdef',
        nonce: 'c38beab4-9713-421c-aa44-960b8cc85c44',
        platform: 'linux',
        deviceFamily: null,
      );
      final accepted = await Ed25519().verify(
        fields.v3.codeUnits,
        signature: Signature(
          base64UrlDecodeLenient(
            '-alKrPqebzfJewg1mIzdiKmmEG9vwdpLE0SZ4kbhzl3RtQ1UwKuB1a6Wh2L8lf8i'
            '_4Ys_L1g7dLKwSMtVRodAA',
          ),
          publicKey: SimplePublicKey(
            base64UrlDecodeLenient(
              'q8e0R08a3UXHxErnjaQ9hUOxO5pjHpy5QwlMnZpDtgw',
            ),
            type: KeyPairType.ed25519,
          ),
        ),
      );
      expect(accepted, isTrue);
    });

    test('matches the vector of an Android operator', () async {
      final identity = await DeviceIdentity.fromSeed(seed);
      expect(identity.publicKey, 'A6EHv_POEL4dcN0Y50vAmWfk1jCbpQ1fHdyGZBJVMbg');
      expect(
        identity.deviceId,
        '56475aa75463474c0285df5dbf2bcab7'
        '3da651358839e9b77481b2eab107708c',
      );
      final fields = SignedConnect(
        deviceId: identity.deviceId,
        clientId: 'openclaw-android',
        clientMode: 'ui',
        role: 'operator',
        scopes: const ['operator.read', 'operator.write'],
        signedAtMs: 1798300000000,
        token: 'tok_example',
        nonce: '5b0c1c1e-6f3a-4d0e-9f57-3a1c0f1f7a10',
        platform: 'android',
        deviceFamily: 'Android',
      );
      expect(
        await identity.sign(fields.v3),
        'NGd6bBAm4-N0nbeKhdyMkfxaw6KuO4gL5oQnsSUb_V9yXxq2a6N8qwvkJy67LZDunaBHS'
        '51D7eDBG9y37QWRBA',
      );
      expect(
        await identity.sign(fields.v2),
        'LSP4g4FXokaOG2h3u_nCOETB3wNuAig9bh4OnAkM1ERSMbJof5StjK6K05rKmrofzZ0m8'
        'RCY734OrrT26xVwCQ',
      );
    });

    test('matches the vector of an iPhone node', () async {
      final identity = await DeviceIdentity.fromSeed(seed);
      final fields = SignedConnect(
        deviceId: identity.deviceId,
        clientId: 'openclaw-ios',
        clientMode: 'node',
        role: 'node',
        scopes: const [],
        signedAtMs: 1798243200000,
        token: 'example-bootstrap-token',
        nonce: '11111111-2222-4333-8444-555555555555',
        platform: 'iOS 26.1.0',
        deviceFamily: 'iPhone',
      );
      expect(fields.v3, endsWith('|ios 26.1.0|iphone'));
      expect(fields.v2, contains('|node|node||1798243200000|'));
      expect(
        await identity.sign(fields.v3),
        'Wn3jriyTjD_KQPhww_JRcZmcQ6YwFRkFsQn-x4uS1D2pfekE6R0acSPClw2eLZjDDJqkH'
        '9ELFwRj7kTwfTRpDA',
      );
    });

    test('lower-cases ASCII letters only', () {
      const fields = SignedConnect(
        deviceId: 'd',
        clientId: 'c',
        clientMode: 'm',
        role: 'r',
        scopes: [],
        signedAtMs: 1,
        token: '',
        nonce: 'n',
        platform: ' Android ',
        deviceFamily: 'ÄPFEL İ',
      );
      expect(fields.v3, 'v3|d|c|m|r||1||n|android|Äpfel İ');
    });
  });

  group('identity', () {
    test('is created once and found again', () async {
      final store = MemorySecretStore();
      final first = await DeviceIdentity.load(store);
      final second = await DeviceIdentity.load(store);
      expect(second.deviceId, first.deviceId);
      await DeviceIdentity.forget(store);
      expect(
        (await DeviceIdentity.load(store)).deviceId,
        isNot(first.deviceId),
      );
    });

    test('is not replaced when the stored key is damaged', () async {
      final store = MemorySecretStore();
      await store.write('openclaw.device.seed', 'short');
      await expectLater(DeviceIdentity.load(store), throwsStateError);
      expect(await store.read('openclaw.device.seed'), 'short');
    });
  });

  group('token store', () {
    test('keeps gateways, devices and roles apart', () async {
      final tokens = DeviceTokenStore(MemorySecretStore());
      await tokens.write(
        const DeviceToken('a', scopes: ['operator.read'], issuedAtMs: 7),
        gatewayId: 'g1',
        deviceId: 'd',
        role: 'operator',
      );
      final found = await tokens.read(
        gatewayId: 'g1',
        deviceId: 'd',
        role: 'operator',
      );
      expect(found!.value, 'a');
      expect(found.scopes, ['operator.read']);
      expect(found.issuedAtMs, 7);
      for (final (gateway, device, role) in [
        ('g2', 'd', 'operator'),
        ('g1', 'e', 'operator'),
        ('g1', 'd', 'node'),
      ]) {
        final other = await tokens.read(
          gatewayId: gateway,
          deviceId: device,
          role: role,
        );
        expect(other, isNull);
      }
    });
  });

  group('client identity', () {
    test('uses the exact strings of the official apps', () {
      final android = ClientIdentity.android(
        appVersion: '2.0.0',
        deviceName: 'My Pixel',
        osVersion: '16',
      );
      expect(android.toJson(mode: 'node'), {
        'id': 'openclaw-android',
        'displayName': 'My Pixel (FlutterClaw)',
        'version': '2.0.0',
        'platform': 'android',
        'deviceFamily': 'Android',
        'mode': 'node',
      });
      expect(android.userAgent, 'FlutterClaw/2.0.0 (Android 16)');

      final phone = ClientIdentity.ios(
        appVersion: '2.0.0',
        deviceName: '',
        osVersion: '26.1',
      );
      expect(phone.platform, 'iOS 26.1.0');
      expect(phone.deviceFamily, 'iPhone');
      expect(phone.displayName, 'FlutterClaw');
      final pad = ClientIdentity.ios(
        appVersion: '2.0.0',
        deviceName: 'Pad',
        osVersion: '26',
        isPad: true,
      );
      expect(pad.platform, 'iPadOS 26.0.0');
      expect(pad.deviceFamily, 'iPad');
    });

    test('leaves out what the system reports as blank', () {
      final phone = ClientIdentity.android(
        appVersion: '2.0.0',
        deviceName: 'Phone',
        modelIdentifier: '',
        instanceId: ' ',
        locale: '',
        timeZone: '',
      );
      expect(phone.locale, isNull);
      expect(phone.toJson(mode: 'ui').values, everyElement(isNotEmpty));
    });
  });
}
