import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

/// "Basic" and "bearer" are ordinary words, and names of a kind of secret.
void main() {
  group('stays as it is', () {
    for (final text in const [
      'A basic understanding of statistics helps.',
      'Basic instructions: stir for five minutes.',
      'Basic subscription includes three seats.',
      'basic vocabulary in Italian',
      'The bearer certificates were sold.',
      'Settings, Basic Information',
      '# Basic compilation',
      'basic JavaScript for children',
      'Ring bearer accessories',
      r'curl -H "Authorization: Bearer $TOKEN" https://a.example',
      'Authorization: Bearer <access_token>',
      r"headers = {'Authorization': f'Bearer {token}'}",
    ]) {
      test(text, () => expect(redactSecrets(text), text));
    }
  });

  group('is hidden', () {
    for (final (text, hidden) in const [
      ('Bearer abcdefgh12345678', 'Bearer [redacted]'),
      ('bearer QmFzZVRva2VuVmFsdWU', 'bearer [redacted]'),
      ('Basic YW5hOnNlY3JldA==', 'Basic [redacted]'),
      ('basic dXNlcjpwYXNzd29yZA', 'basic [redacted]'),
      ('Authorization: Bearer onlyletters', 'Authorization: Bearer [redacted]'),
      (
        "-H 'Authorization: Basic onlyletters' https://a.example",
        "-H 'Authorization: Basic [redacted]' https://a.example",
      ),
      (
        '{"authorization": "Bearer onlyletters"}',
        '{"authorization": "Bearer [redacted]"}',
      ),
    ]) {
      test(text, () => expect(redactSecrets(text), hidden));
    }
  });
}
