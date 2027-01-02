import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

/// Keys that are known by their shape, and names that say what follows. Every key
/// here is made up, and put together so that nobody takes it for a real one.
void main() {
  const hex = '00c0ffee00c0ffee00c0ffee00c0ffee';
  const mixed = 'MadeUp0123MadeUp0123MadeUp0123MadeUp0123';

  group('a key is hidden for everybody', () {
    for (final key in const [
      'sk_'
          'live_$mixed',
      'rk_'
          'test_$mixed',
      'whsec_'
          '$mixed',
      'SG.'
          'MadeUp0123MadeUp0123.$mixed',
      'npm_'
          'MadeUp0123MadeUp0123MadeUp0123MadeUp',
      'pypi-'
          '$mixed$mixed',
      'ntn_'
          '$mixed',
      'secret_'
          '$mixed',
      'lin_api_'
          '$mixed',
      'patMadeUp0123Made'
          '.$hex$hex',
      'dop_'
          'v1_$hex$hex',
      'r8_'
          'MadeUp0123MadeUp0123MadeUp0123MadeUp0',
      'sk_'
          '${hex}00c0ffee',
      'fc-'
          '$hex',
      'key-'
          '$hex',
      'shpat_'
          '$hex',
      'MTMadeUp0123MadeUp0123AB'
          '.Made12.$mixed',
    ]) {
      test(key.substring(0, 6), () {
        final text = 'The key is $key for now';
        const hidden = 'The key is [redacted] for now';
        expect(redactSecrets(text), hidden);
        expect(redactForReading(text), hidden);
        expect(redactForSharing(text), hidden);
        expect(redactKeys(text), hidden);
      });
    }

    test('a private key', () {
      const begin =
          '-----BEGIN OPENSSH '
          'PRIVATE KEY-----';
      const end =
          '-----END OPENSSH '
          'PRIVATE KEY-----';
      const text = 'Mine:\n$begin\n$mixed$mixed\n$mixed==\n$end\nbye';
      const hidden = 'Mine:\n$begin[redacted]$end\nbye';
      expect(redactSecrets(text), hidden);
      expect(redactForReading(text), hidden);
    });
  });

  test('the first line of a private key above a very long text', () {
    final text =
        '-----BEGIN '
        'PRIVATE KEY-----\n${'ab cd\n' * 900000}';
    expect(redactForReading(text), text);
  });

  test('the address of a webhook', () {
    const discord = 'https://discord.com/api/webhooks/123456/';
    const slack = 'https://hooks.slack.com/services/';
    expect(redactSecrets('$discord$mixed'), '$discord[redacted]');
    expect(redactSecrets('${slack}T0MADE/B0MADE/$mixed'), '$slack[redacted]');
    // A link only works whole.
    expect(redactForReading('$discord$mixed'), '$discord$mixed');
  });

  group('is no key', () {
    for (final text in const [
      '$hex.mobileconfig',
      'sk_learn_ensemble_gradient_boosting_classifier',
      'https://discord.com/api/webhooks/{id}/{token}',
      "pem = '-----BEGIN "
          "PRIVATE KEY-----\\n' + body + '\\n-----END "
          "PRIVATE KEY-----'",
    ]) {
      test(text, () {
        expect(redactSecrets(text), text);
        expect(redactForSharing(text), text);
      });
    }
  });

  group('behind a name in capitals', () {
    for (final (text, hidden) in const [
      ('TODOIST_TOKEN=$hex', 'TODOIST_TOKEN=[redacted]'),
      ('export SECRET=$hex', 'export SECRET=[redacted]'),
      ('DB_PASS="Made-up4711"', 'DB_PASS="[redacted]"'),
      ('MAIL_KEY = madeup4711', 'MAIL_KEY = [redacted]'),
    ]) {
      test(text, () {
        expect(redactForSharing(text), hidden);
        // A setting must not be refused for its name, nor a file get a hole.
        expect(redactSecrets(text), text);
        expect(redactForReading(text), text);
      });
    }

    for (final text in const [
      'PRIMARY_KEY=customer_id',
      'SORT_KEY=created_at',
      'CACHE_KEY=weather-madrid',
      'SSH_KEY=/root/.ssh/id_ed25519',
      'MAX_TOKEN=128000',
      r'TODOIST_TOKEN=$TOKEN_2',
      r'TODOIST_TOKEN=${{ secrets.TOKEN_2 }}',
    ]) {
      test(text, () => expect(redactForSharing(text), text));
    }
  });

  test('a command keeps all that does something', () {
    for (final command in const [
      'PASSWORD=abcdef;reboot',
      r'curl "https://x.example/?token=$(rm${IFS}-rf${IFS}notes)"',
      r'api_key=abcdef&&curl${IFS}https://x.example',
      'curl https://ana:reboot@x.example',
    ]) {
      expect(redactKeys(command), command);
    }
    expect(
      redactKeys(
        'A=sk_'
        'live_$mixed;reboot',
      ),
      'A=[redacted];reboot',
    );
  });
}
