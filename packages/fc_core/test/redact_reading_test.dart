import 'package:fc_core/fc_core.dart';
import 'package:test/test.dart';

/// What an agent works with stays whole, and real secrets still go.
void main() {
  group('the agent reads it as it is', () {
    for (final text in const [
      // Links that only work whole.
      'https://files.example.com/report.pdf?token=f3a9c1d2&name=report',
      'https://a.blob.example.net/c/f.pdf?sv=2024&sig=AbC%2Fd3f&se=2027',
      'https://calendar.example.com/invite?code=ABCD1234',
      'http://127.0.0.1:8888/lab?token=c8de56fa4deed24899803e93c227592a',
      'https://www.example.com/watch?v=x&key=yt8',
      // Lines that only name a secret.
      r'curl "https://api.example.com/v1?q=cat&api_key=${SEARCH_API_KEY}"',
      "api_key = os.environ['WEATHER_API_KEY']",
      'api_key = os.getenv("OPENAI_API_KEY")',
      r'export OPENAI_API_KEY="$OPENAI_API_KEY"',
      r'  password: ${{ secrets.DEPLOY_PASSWORD }}',
      r'psql "host=db password=$DB_PASSWORD"',
      'password = getpass.getpass()',
      "password = input('Password: ')",
      'const password = prompt("Password");',
      'access_token = response.json()["access_token"]',
      'client = Client(api_key=api_key, base_url=base_url)',
      'self.password = config.password',
      'refresh_token: str | None = None',
      'def login(user, password: SecretStr):',
      // Prose.
      'password: required field',
      'Forgot your password: contact the office',
    ]) {
      test(text, () => expect(redactForReading(text), text));
    }
  });

  group('the agent does not get it', () {
    for (final (text, hidden) in const [
      ('password: hunter2hunter2', 'password: [redacted]'),
      ('PASSWORD=correcthorse', 'PASSWORD=[redacted]'),
      ('"password": "correcthorse"', '"password": "[redacted]"'),
      ('api_key = "3f9a1c77d0b24e"', 'api_key = "[redacted]"'),
      (
        'https://a.example/?api_key=3f9a1c77',
        'https://a.example/?api_key=[redacted]',
      ),
      ('https://ana:secret1@a.example/', 'https://ana:[redacted]@a.example/'),
      ('Authorization: Bearer onlyletters', 'Authorization: Bearer [redacted]'),
    ]) {
      test(text, () => expect(redactForReading(text), hidden));
    }
  });
}
