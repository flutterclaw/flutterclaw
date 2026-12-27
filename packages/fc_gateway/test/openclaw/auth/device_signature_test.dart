import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/src/openclaw/auth/device_signature.dart';
import 'package:fc_gateway/src/openclaw/wire/connect_params.dart';
import 'package:test/test.dart';

/// Signatures of the reference and of its Android app, which every program has
/// to agree with.
void main() {
  JsonMap android(String signature) => {
    'minProtocol': 4,
    'maxProtocol': 4,
    'client': {
      'id': 'openclaw-android',
      'version': '1',
      'platform': 'android',
      'deviceFamily': 'Android',
      'mode': 'ui',
    },
    'role': 'operator',
    'scopes': ['operator.read', 'operator.write'],
    'auth': {'token': 'tok_example'},
    'device': {
      'id': '56475aa75463474c0285df5dbf2bcab73da651358839e9b77481b2eab107708c',
      'publicKey': 'A6EHv_POEL4dcN0Y50vAmWfk1jCbpQ1fHdyGZBJVMbg',
      'signature': signature,
      'signedAt': 1798300000000,
      'nonce': '5b0c1c1e-6f3a-4d0e-9f57-3a1c0f1f7a10',
    },
  };

  /// A frame a real program sent to a lab server.
  final backend = <String, Object?>{
    'minProtocol': 4,
    'maxProtocol': 4,
    'client': {
      'id': 'gateway-client',
      'version': '1',
      'platform': 'linux',
      'mode': 'ui',
    },
    'role': 'operator',
    'scopes': [
      'operator.admin',
      'operator.read',
      'operator.write',
      'operator.approvals',
      'operator.questions',
      'operator.pairing',
    ],
    'auth': {'token': 'lab-shared-token-0123456789abcdef'},
    'device': {
      'id': 'eb5a2bbb31cd1010a95c35a05ad2dbaee4f74016a9f73699e6e653ee3b03842e',
      'publicKey': 'q8e0R08a3UXHxErnjaQ9hUOxO5pjHpy5QwlMnZpDtgw',
      'signature':
          '-alKrPqebzfJewg1mIzdiKmmEG9vwdpLE0SZ4kbhzl3RtQ1UwKuB1a6Wh2L8lf8i'
          '_4Ys_L1g7dLKwSMtVRodAA',
      'signedAt': 1798326937401,
      'nonce': 'c38beab4-9713-421c-aa44-960b8cc85c44',
    },
  };

  const v3 =
      'NGd6bBAm4-N0nbeKhdyMkfxaw6KuO4gL5oQnsSUb_V9yXxq2a6N8qwvkJy67LZDunaBHS51D'
      '7eDBG9y37QWRBA';
  const v2 =
      'LSP4g4FXokaOG2h3u_nCOETB3wNuAig9bh4OnAkM1ERSMbJof5StjK6K05rKmrofzZ0m8RCY'
      '734OrrT26xVwCQ';

  for (final (name, frame) in [
    ('version 3', android(v3)),
    ('version 2', android(v2)),
    ('a real program', backend),
  ]) {
    test('the published signature of $name is valid', () async {
      final params = ConnectParams.read(frame);
      final key = parsePublicKey(params.device!.publicKey)!;
      expect(deviceIdOf(key), params.device!.id);
      expect(await isSignatureValid(params, key), isTrue);
    });
  }

  test('a signature is for one token, nonce and set of scopes', () async {
    for (final change in <JsonMap>[
      {
        'auth': {'token': 'other'},
      },
      {
        'scopes': ['operator.admin'],
      },
      {'role': 'node'},
    ]) {
      final params = ConnectParams.read({...android(v3), ...change});
      final key = parsePublicKey(params.device!.publicKey)!;
      expect(await isSignatureValid(params, key), isFalse);
    }
  });

  test('keys are read in every spelling', () {
    final raw = parsePublicKey('A6EHv_POEL4dcN0Y50vAmWfk1jCbpQ1fHdyGZBJVMbg');
    expect(raw, hasLength(32));
    expect(parsePublicKey('A6EHv/POEL4dcN0Y50vAmWfk1jCbpQ1fHdyGZBJVMbg='), raw);
    expect(parsePublicKey('A6EH'), isNull);
    expect(parsePublicKey('***'), isNull);
  });
}
