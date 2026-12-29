import 'package:fc_runtime/src/migration/imported_provider.dart';
import 'package:test/test.dart';

void main() {
  // By place and name of its keys the second move knows whether 2.0.0 left an
  // account as it is.
  test('a key of two accounts is that of the first which 2.0.0 knew', () {
    final provider = ImportedProvider('openai', null)
      ..host = 'api.openai.com'
      ..addKey('same-key-1', label: 'Without an address', company: 'custom')
      ..addKey('other-key-1', label: 'Other')
      ..addKey('same-key-1', label: null)
      ..addKey('same-key-1', label: 'Third');
    expect(provider.keys, hasLength(2));
    expect(
      [
        for (final key in provider.in200.credentials)
          (key.id, key.secret, key.label),
      ],
      [('key-v1-1', 'other-key-1', 'Other'), ('key-v1-2', 'same-key-1', null)],
    );
  });
}
