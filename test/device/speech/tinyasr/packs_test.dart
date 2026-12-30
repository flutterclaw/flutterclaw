import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/device/speech/tinyasr/packs.dart';

void main() {
  test('a language is found by its tag', () {
    final spanish = tinyAsrPackFor('es-MX')!;
    expect(spanish.model.name, 'en-es-it-pt.tzf');
    expect(spanish.code, startsWith('es'));
    expect(tinyAsrPackFor('es_MX')!.code, spanish.code);
    expect(tinyAsrPackFor('ES')!.model, same(spanish.model));
    expect(tinyAsrPackFor('tlh'), isNull);
    expect(tinyAsrPackFor(''), isNull);
  });

  test('every language has a model, whose address is pinned and safe', () {
    expect(tinyAsrLanguages.length, greaterThan(70));
    for (final language in tinyAsrLanguages) {
      final model = tinyAsrPackFor(language)!.model;
      expect(model.sha256, matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(model.name, matches(RegExp(r'^[\w-]+\.tzf$')));
      expect(model.bytes, inInclusiveRange(10 << 20, 60 << 20));
      expect(model.uri.scheme, 'https');
      expect(model.uri.path, contains(RegExp(r'/resolve/[0-9a-f]{40}/')));
    }
  });
}
