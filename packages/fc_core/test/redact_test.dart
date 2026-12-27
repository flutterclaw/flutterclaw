import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

void main() {
  group('the outline of an error', () {
    test('does not repeat the text that could not be read', () {
      const said = '{"text": "Meet me at the lake"';
      late final Object error;
      try {
        jsonDecode(said);
      } on FormatException catch (caught) {
        error = caught;
      }
      expect('$error', contains('lake'));
      expect(errorOutline(error), startsWith('FormatException: '));
      expect(errorOutline(error), isNot(contains('lake')));
      // Some errors come from another isolate, as a text.
      expect(errorOutline('$error'), startsWith('FormatException: '));
      expect(errorOutline('$error'), isNot(contains('lake')));
    });

    test('has no credentials', () {
      expect(
        errorOutline(StateError('Bearer abcdefgh12345678')),
        'Bad state: Bearer [redacted]',
      );
    });
  });
}
