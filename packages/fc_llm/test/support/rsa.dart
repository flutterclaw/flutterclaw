import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';

/// A key made for these tests. It protects nothing.
final class TestSigner {
  TestSigner({required this.kid, required String n, required String d})
    : _n = BigInt.parse(n, radix: 16),
      _d = BigInt.parse(d, radix: 16);

  final String kid;
  final BigInt _n;
  final BigInt _d;

  JsonMap get jwk => {
    'kty': 'RSA',
    'kid': kid,
    'alg': 'RS256',
    'use': 'sig',
    'n': base64UrlNoPad(_bytes(_n)),
    'e': 'AQAB',
  };

  String sign(JsonMap claims) {
    final head = _part({'alg': 'RS256', 'kid': kid, 'typ': 'JWT'});
    final text = '$head.${_part(claims)}';
    final digest = [
      ...hexToBytes('3031300d060960864801650304020105000420'),
      ...sha256.convert(ascii.encode(text)).bytes,
    ];
    final block = [
      0,
      1,
      ...List.filled(256 - 3 - digest.length, 0xff),
      0,
      ...digest,
    ];
    final signature = BigInt.parse(hexEncode(block), radix: 16).modPow(_d, _n);
    return '$text.${base64UrlNoPad(_bytes(signature))}';
  }

  static String _part(JsonMap json) =>
      base64UrlNoPad(utf8.encode(jsonEncode(json)));

  static Uint8List _bytes(BigInt value) =>
      hexToBytes(value.toRadixString(16).padLeft(512, '0'));
}

Uint8List hexToBytes(String hex) => Uint8List.fromList([
  for (var i = 0; i < hex.length; i += 2)
    int.parse(hex.substring(i, i + 2), radix: 16),
]);

final TestSigner testSigner = TestSigner(
  kid: 'test-key',
  n:
      'aa9a0ead5924bdc37dbe90124ea528290e69b3e8431a64644ff901028bfbade2'
      '6ff0c86fad4c9b3b0ae4526267198525876bbe3a3f01e6c5ed46f4624669b628'
      'f082304ff2ec6b2fed8b08abe33ac1b44edcd6843b4a4f2a29ba06988993505b'
      '64512778fd0bf7eae586add8015ad53513caf0dea992933f7927d7f68e3011df'
      'dc189e7c2c984335805b81aad70495e9a867096a2fb123d1a6cdd76864c48d23'
      '620e331971046e5e5ca931c9f5d1beb8a662e6c291af3f5cb6411011501352f3'
      '9874776053754213604f9a234f2cc239ca9ef47640b03d10b8360e3b4374c89d'
      '65eb982cf016e3958cc7576e1cd1dc5178ed59960e681b4a29d72334a2d2f8e9',
  d:
      'afbcdedda6f4781e470be471575e3e4e7cb05a4929c6a81fc559e5b66fe8a4a8'
      '9b5357c5e2a90546fee3501259ce2a200cadea5929ca95a4d1d5c3acf087b8c3'
      'd76ce4c396a3ff8e718e45327b726d5385e16b80ef6a8ebe0a19bceda8da7d6e'
      '879a29a53255ffde92edf76a898abe125cff32bccbc557b58ce2844f510d277a'
      'da3a7c4f9ac0bc69c33707a4bf13a1bcf7a25f95fe98a62a47b200daaa9a011c'
      '93d6d150f62c3e3c63e39f0c2938dd6b610fdbba5ad6fe2695acd32ff61f591f'
      '665d3bedf8340305afef4fb7b8ba1dcde2130a0ca8a829357299a9b273cbf1ae'
      '28412cd79a7a4a0ff7787f6a8569a38b75de16c797df3df450e81c2df1eddb1',
);
