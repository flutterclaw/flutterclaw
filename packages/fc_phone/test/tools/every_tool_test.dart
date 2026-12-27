import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:test/test.dart';

import 'support/every_call.dart';
import 'support/harness.dart';

Future<Harness> _ready(Sample sample) async {
  final h = Harness(isAndroid: sample.isAndroid);
  await fill(h);
  return h;
}

String _name(Sample sample) =>
    '${sample.tool} ${sample.arguments['action'] ?? ''}';

void main() {
  group('every operation', () {
    for (final sample in samples()) {
      test('${_name(sample)} succeeds and leaves nothing behind', () async {
        final h = await _ready(sample);

        final result = await h.call(sample.tool, sample.arguments);

        expect(result.isError, isFalse, reason: result.text);
        expect(h.phone.leftovers, isEmpty);
      });

      test('${_name(sample)} passes on each obstacle of the phone', () async {
        final probe = await _ready(sample);
        await probe.call(sample.tool, sample.arguments);
        final used = probe.phone.called.toSet();
        expect(used, isNotEmpty);

        for (final call in used) {
          for (final error in <Exception>[
            const PhoneUnavailable(Obstacle.busy, 'Busy, try again.'),
            const PhoneFailed('It did not work.'),
          ]) {
            final h = await _ready(sample);
            h.phone.fail(call, error);

            final result = await h.call(sample.tool, sample.arguments);

            expect(result.isError, isTrue, reason: '$call: ${result.text}');
            expect(result.text, '$error', reason: call);
            expect(h.phone.leftovers, isEmpty, reason: call);
          }
        }
      });

      test('${_name(sample)} stops at once when cancelled', () async {
        final probe = await _ready(sample);
        await probe.call(sample.tool, sample.arguments);

        for (final call in probe.phone.called.toSet()) {
          final h = await _ready(sample);
          final sheet = h.phone.hold(call);
          final cancel = CancelToken();
          final result = h.call(sample.tool, sample.arguments, cancel: cancel);
          final outcome = expectLater(
            result,
            throwsA(isA<CancelledException>()),
            reason: call,
          );
          while (!h.phone.called.contains(call)) {
            await Future<void>.delayed(Duration.zero);
          }
          cancel.cancel();
          await outcome.timeout(const Duration(seconds: 2));
          // What the user does afterwards leaves no file behind.
          sheet.complete();
          await Future<void>.delayed(const Duration(milliseconds: 5));
          expect(h.phone.leftovers, isEmpty, reason: call);
        }
      });
    }
  });

  test('nonsense as arguments never breaks a tool', () async {
    final nonsense = <Object?>[
      null,
      -1,
      1e300,
      double.nan,
      true,
      '',
      'x' * 200000,
      '\u0000',
      '../../../../etc/passwd',
      '2027-02-29T99:99',
      <Object?>[],
      <Object?>[1, null],
      <String, Object?>{},
      <Object?>[
        <String, Object?>{'metric': 7, 'value': 'much'},
      ],
      <Object?>['a\u0000b'],
    ];
    for (final sample in samples()) {
      final h = await _ready(sample);
      final offered = h.tool(sample.tool)!.descriptor.parameters;
      final names = (offered['properties']! as Map<String, Object?>).keys;
      for (final name in {...names, 'action'}) {
        for (final value in nonsense) {
          final arguments = {...sample.arguments, name: value};
          if (value is double && value.isNaN && name == 'action') continue;

          final result = await h.call(sample.tool, arguments);

          expect(
            result.text,
            isNot(contains('failed unexpectedly')),
            reason: '${sample.tool} $name',
          );
        }
      }
      expect(h.phone.leftovers, isEmpty, reason: _name(sample));
      // Nothing was written next to the workspace.
      expect(File('${h.workspace.parent.path}/etc').existsSync(), isFalse);
    }
  });
}
