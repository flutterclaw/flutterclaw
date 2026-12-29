import 'dart:math';
import 'dart:typed_data';

import 'package:fc_whatsapp/src/proto/proto_reader.dart';
import 'package:fc_whatsapp/src/proto/proto_writer.dart';
import 'package:test/test.dart';

Uint8List _bytes(List<int> bytes) => Uint8List.fromList(bytes);

ProtoReader _first(List<int> bytes) => ProtoReader(_bytes(bytes))..moveNext();

void main() {
  test('writes the examples of the specification', () {
    final writer = ProtoWriter()
      ..integer(1, 150)
      ..text(2, 'testing');
    expect(writer.toBytes(), [
      ...[0x08, 0x96, 0x01],
      ...[0x12, 0x07, 0x74, 0x65, 0x73, 0x74, 0x69, 0x6e, 0x67],
    ]);
  });

  test('gives every kind of value back', () {
    final inner = (ProtoWriter()..text(1, 'inside')).toBytes();
    final bytes =
        (ProtoWriter()
              ..integer(1, -1)
              ..integer(2, 0x7fffffffffffffff)
              ..integer(3, null)
              ..boolean(4, true)
              ..fixed32(5, 0xfffffffe)
              ..fixed64(6, -2)
              ..float32(7, 0.5)
              ..float64(8, 41.387)
              ..text(9, 'año 😀')
              ..bytes(10, inner)
              ..integers(11, [1, 300])
              ..bytes(ProtoReader.maxField, Uint8List(0)))
            .toBytes();
    final reader = ProtoReader(bytes);
    final fields = <int>[];
    while (reader.moveNext()) {
      fields.add(reader.field);
      switch (reader.field) {
        case 1:
          expect(reader.integer(), -1);
          expect(reader.uint32(), 0xffffffff);
        case 2:
          expect(reader.integer(), 0x7fffffffffffffff);
        case 4:
          expect(reader.boolean(), isTrue);
        case 5:
          expect(reader.fixed32(), 0xfffffffe);
        case 6:
          expect(reader.fixed64(), -2);
        case 7:
          expect(reader.float32(), 0.5);
        case 8:
          expect(reader.float64(), 41.387);
        case 9:
          expect(reader.text(), 'año 😀');
        case 10:
          final message = reader.message()..moveNext();
          expect(message.text(), 'inside');
          expect(message.moveNext(), isFalse);
        case ProtoReader.maxField:
          expect(reader.bytes(), isEmpty);
      }
    }
    expect(fields, [1, 2, 4, 5, 6, 7, 8, 9, 10, 11, 11, ProtoReader.maxField]);
  });

  test('keeps a field it does not know as it is', () {
    final bytes =
        (ProtoWriter()
              ..text(1, 'known')
              ..fixed64(77, 5)
              ..text(78, 'new'))
            .toBytes();
    final reader = ProtoReader(bytes);
    final kept = ProtoWriter();
    while (reader.moveNext()) {
      if (reader.field == 1) {
        kept.text(1, reader.text());
      } else {
        kept.raw(reader.raw());
      }
    }
    expect(kept.toBytes(), bytes);
  });

  test('reads repeated numbers alone and packed', () {
    final packed =
        (ProtoWriter()
              ..packed(1, [])
              ..packed(4, [3, 270, 86942]))
            .toBytes();
    expect(packed, [0x22, 0x06, 0x03, 0x8e, 0x02, 0x9e, 0xa7, 0x05]);
    expect(_first(packed).integers(), [3, 270, 86942]);
    expect(_first([0x08, 0x05]).integers(), [5]);
    expect(_first([0x0a, 0x03, 0x05, 0xac, 0x02]).integers(), [5, 300]);
    expect(
      () => _first([0x0a, 0x01, 0xac, 0x02]).integers(),
      throwsFormatException,
    );
  });

  test('puts a sign in place of what is not UTF-8', () {
    expect(_first([0x0a, 0x02, 0x41, 0xff]).text(), 'A�');
  });

  group('refuses', () {
    final broken = {
      'a number that is cut off': [0x08, 0x96],
      'a number without an end': [0x08, ...List.filled(12, 0xff)],
      'a number of more than 64 bits': [0x08, ...List.filled(9, 0xff), 0x02],
      'a missing value': [0x08],
      'field zero': [0x02, 0x00],
      'a group': [0x0b, 0x0c],
      'an unknown type': [0x0e, 0x00],
      'a length beyond the end': [0x0a, 0x05, 0x01],
      'a negative length': [0x0a, ...List.filled(9, 0xff), 0x01],
      'a short fixed number': [0x0d, 0, 0, 0],
      'a short long number': [0x09, 0, 0, 0, 0],
    };
    for (final MapEntry(:key, :value) in broken.entries) {
      test(key, () {
        expect(() => _first(value), throwsFormatException);
      });
    }

    test('the wrong type of a field', () {
      expect(_first([0x08, 0x01]).bytes, throwsFormatException);
      expect(_first([0x0a, 0x00]).integer, throwsFormatException);
      expect(_first([0x0a, 0x00]).fixed32, throwsFormatException);
    });

    test('messages that lie in each other without an end', () {
      var bytes = Uint8List(0);
      for (var i = 0; i < 100; i++) {
        bytes = (ProtoWriter()..bytes(1, bytes)).toBytes();
      }
      void descend(ProtoReader reader) {
        while (reader.moveNext()) {
          descend(reader.message());
        }
      }

      expect(() => descend(ProtoReader(bytes)), throwsFormatException);
    });

    test('a message that is too long', () {
      expect(
        ProtoReader(Uint8List(ProtoReader.maxBytes + 1)).moveNext,
        throwsFormatException,
      );
    });
  });

  test('ends on any input', () {
    final random = Random(1);
    for (var i = 0; i < 5000; i++) {
      final reader = ProtoReader(
        _bytes([
          for (var n = random.nextInt(40); n > 0; n--) random.nextInt(256),
        ]),
      );
      try {
        while (reader.moveNext()) {
          reader.raw();
        }
      } on FormatException {
        // One of the two right ways to end.
      }
    }
  });
}
