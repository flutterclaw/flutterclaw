import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:fc_whatsapp/src/wire/node.dart';
import 'package:fc_whatsapp/src/wire/node_reader.dart';
import 'package:fc_whatsapp/src/wire/node_tags.dart';
import 'package:fc_whatsapp/src/wire/node_writer.dart';
import 'package:fc_whatsapp/src/wire/token_table.dart';
import 'package:test/test.dart';

void main() {
  final vectors = jsonDecode(
    File('test/vectors/wire_nodes.json').readAsStringSync(),
  ) as Map<String, Object?>;

  test('has the words of WhatsApp Web', () {
    final words = jsonEncode([singleTokens, ...doubleTokens]);
    expect(sha256.convert(utf8.encode(words)).toString(), vectors['words']);
  });

  group('like the reference:', () {
    for (final vector in _list(vectors['nodes'])) {
      test('${vector['name']}', () {
        final encoded = base64Decode(vector['encoded']! as String);
        expect(encodeNode(_node(vector['node'])), encoded);
        expect(_plain(decodeNode(encoded)), vector['decoded']);
      });
    }

    test('a million bytes', () {
      final bytes = Uint8List.fromList(
        List.generate(1 << 20, (i) => i * 7 & 255),
      );
      final encoded = encodeNode(WaNode.bytes('b', bytes));
      expect('${sha256.convert(encoded)}', vectors['millionBytesSha256']);
      expect(decodeNode(encoded).bytes, bytes);
    });

    for (final vector in _list(vectors['received'])) {
      test('${vector['name']}', () {
        final encoded = base64Decode(vector['encoded']! as String);
        expect(_plain(decodeNode(encoded)), vector['decoded']);
      });
    }
  });

  test('gives every word back', () {
    for (final word in [...singleTokens, ...doubleTokens.expand((e) => e)]) {
      expect(decodeNode(encodeNode(WaNode(word))).tag, word);
    }
  });

  test('reads what an element has', () {
    final node = WaNode(
      'message',
      attributes: const {'from': '34600000000:5@s.whatsapp.net', 't': '17'},
      children: [
        const WaNode.text('body', '123'),
        WaNode.bytes('enc', utf8.encode('one')),
        WaNode.bytes('enc', utf8.encode('two')),
      ],
    );
    expect(node['t'], '17');
    expect(node.number('t'), 17);
    expect(node.number('from'), isNull);
    expect(node.address('from')?.device, 5);
    expect(node.address('t'), isNull);
    expect(node.child('body')?.bytes, utf8.encode('123'));
    expect(node.child('enc')?.text, 'one');
    expect(node.childrenNamed('enc').map((n) => n.text), ['one', 'two']);
    expect(node.child('none'), isNull);
    expect(node.text, isNull);
    expect('$node', isNot(contains('346')));
    expect('${node.child('body')}', isNot(contains('123')));
  });

  group('refuses', () {
    void refuses(String name, List<int> frame) {
      test(name, () {
        expect(
          () => decodeNode(Uint8List.fromList(frame)),
          throwsFormatException,
        );
      });
    }

    refuses('nothing', []);
    refuses('no element', [0]);
    refuses('an empty list', [0, NodeTag.empty]);
    refuses('something other than a list', [0, 5]);
    refuses('an element without a tag', [0, NodeTag.list8, 1, NodeTag.empty]);
    refuses('a list that is cut off', [0, NodeTag.list8, 3, 19, 4]);
    refuses('children that are not there', [0, NodeTag.list8, 2, 19, 249, 9]);
    refuses('bytes that are not there', [0, 248, 2, 19, NodeTag.bytes8, 9, 1]);
    refuses('four billion bytes', [0, 248, 2, 19, 254, 255, 255, 255, 255]);
    refuses('a short form that is cut off', [0, 248, 1, NodeTag.hex, 3, 1]);
    refuses('an odd short form of nothing', [0, 248, 1, NodeTag.hex, 0x80]);
    refuses('letters that do not exist', [0, 248, 1, NodeTag.digits, 1, 0xcc]);
    refuses('an unknown kind of value', [0, 248, 1, 240]);
    refuses('an address without a server', [0, 248, 1, 250, 3, 0]);
    refuses('what is not compressed as it says', [2, 1, 2, 3, 4]);
    refuses('addresses in each other', [
      0,
      248,
      1,
      ...List.filled(1 << 20, 250),
    ]);
    refuses('devices in each other', [0, 248, 1, ...List.filled(1 << 20, 247)]);

    test('children that lie in each other without an end', () {
      var node = const WaNode('list');
      for (var i = 1; i < maxNodeDepth; i++) {
        node = WaNode('list', children: [node]);
      }
      expect(decodeNode(encodeNode(node)).tag, 'list');
      final deeper = encodeNode(WaNode('list', children: [node]));
      expect(() => decodeNode(deeper), throwsFormatException);
      expect(
        () => decodeNode(
          Uint8List.fromList([
            0,
            for (var i = 0; i < 200000; i++) ...[248, 2, 19, 248, 1],
          ]),
        ),
        throwsFormatException,
      );
    });

    test('more elements than anybody needs', () {
      Uint8List frame(int lists) => encodeNode(
        WaNode(
          'list',
          children: List.filled(
            lists,
            WaNode('list', children: List.filled(50000, const WaNode('to'))),
          ),
        ),
      );
      expect(decodeNode(frame(4)).children, hasLength(4));
      expect(() => decodeNode(frame(5)), throwsFormatException);
    });

    test('what is small and becomes too large', () {
      Uint8List frame(int length) => Uint8List.fromList([
        2,
        ...zlib.encode([
          ...[248, 2, 19, 254],
          for (final shift in [24, 16, 8, 0]) length >> shift & 255,
          ...Uint8List(length),
        ]),
      ]);
      expect(decodeNode(frame(1 << 20)).bytes, hasLength(1 << 20));
      final bomb = frame(64 << 20);
      expect(bomb.length, lessThan(100000));
      expect(() => decodeNode(bomb), throwsFormatException);
      expect(
        () => decodeNode(Uint8List(maxNodeBytes + 2)),
        throwsFormatException,
      );
    });

    test('damaged stanzas, and never anything but that', () {
      final random = Random(1);
      final whole = [
        for (final vector in _list(vectors['nodes']))
          base64Decode(vector['encoded']! as String),
      ];
      for (var i = 0; i < 5000; i++) {
        final bytes = Uint8List.fromList(whole[random.nextInt(whole.length)]);
        for (var n = random.nextInt(4); n >= 0; n--) {
          bytes[random.nextInt(bytes.length)] = random.nextInt(256);
        }
        final end = random.nextInt(bytes.length + 1);
        try {
          decodeNode(Uint8List.sublistView(bytes, 0, end));
        } on FormatException {
          // Most are not valid any more.
        }
      }
    });
  });

  test('does not write what has no form', () {
    expect(() => encodeNode(const WaNode('')), throwsArgumentError);
    expect(
      () => encodeNode(
        WaNode('list', children: List.filled(0x10000, const WaNode('to'))),
      ),
      throwsArgumentError,
    );
  });
}

List<Map<String, Object?>> _list(Object? value) =>
    (value! as List).cast<Map<String, Object?>>();

WaNode _node(Object? value) {
  final json = value! as Map<String, Object?>;
  final tag = json['tag']! as String;
  final texts = (json['attributes']! as Map<String, Object?>)
      .cast<String, String>();
  return switch (json) {
    {'text': final String text} => WaNode.text(tag, text, attributes: texts),
    {'bytes': final String bytes} => WaNode.bytes(
      tag,
      base64Decode(bytes),
      attributes: texts,
    ),
    {'children': final List<Object?> children} => WaNode(
      tag,
      attributes: texts,
      children: [...children.map(_node)],
    ),
    _ => WaNode(tag, attributes: texts),
  };
}

Map<String, Object?> _plain(WaNode node) => {
  'tag': node.tag,
  'attributes': node.attributes,
  ...switch (node.content) {
    final Uint8List bytes => {'bytes': base64Encode(bytes)},
    final String text => {'text': text},
    final List<WaNode> children => {
      'children': [...children.map(_plain)],
    },
    _ => const {},
  },
};
