import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/src/tools/net/shown_address.dart';
import 'package:test/test.dart';

void main() {
  group('people get to see an address', () {
    for (final (whole, shown) in [
      ('https://mcp.example.com/mcp', null),
      ('https://mcp.example.com/v1/my-long-name-for-the-search-of-2026', null),
      ('https://e.example/mcp/0f8fad5b-d9cb-469f-a165-70867728950e', null),
      (
        'https://mcp.example.com/mcp?exaApiKey=0123-4567',
        'https://mcp.example.com/mcp?exaApiKey=***',
      ),
      (
        'https://s.example.com/@a/b/mcp?profile=home&key=short',
        'https://s.example.com/@a/b/mcp?profile=home&key=***',
      ),
      (
        'https://actions.example.com/mcp/sk-ak-0123456789ab/sse',
        'https://actions.example.com/mcp/***/sse',
      ),
      // Long and random, without a word for what it is.
      (
        'https://m.example/api/s/NGI3ZjQ4YTktMGM1Zi00YjA5LWE1ZGY6ZmY/mcp',
        'https://m.example/api/s/***/mcp',
      ),
      (
        'https://m.example/s/0123456789abcdef0123456789abcdef?user=ana',
        'https://m.example/s/***?user=ana',
      ),
    ]) {
      test(whole, () {
        final url = Uri.parse(whole);
        final seen = shownAddress(url);
        expect('$seen', shown ?? whole);
        expect(seen.origin, url.origin);
        expect(shownAddress(seen), seen, reason: 'it was shown before');
      });
    }
  });

  group('a parameter is a secret by its name', () {
    for (final name in [
      ...['key', 'api_key', 'apikey', 'api-key', 'exaApiKey', 'apiToken'],
      ...['auth_token', 'access_token', 'refresh_token', 'client_secret'],
      ...['user_key', 'auth', 'x-auth', 'sig', 'password', 'passphrase'],
    ]) {
      test(name, () {
        for (final rest in [
          '',
          '&profile=home',
          '&profile=home&auth_token=x',
        ]) {
          final whole = Uri.parse(
            'https://server.example/@owner/server/mcp?v=1&$name=short-1$rest',
          );
          final seen = shownAddress(whole);
          expect(
            '$seen',
            'https://server.example/@owner/server/mcp?v=1&$name=***'
                '${rest.replaceFirst('=x', '=***')}',
          );
          expect(shownAddress(seen), seen);
          expect(redactSecrets('$seen'), '$seen');
          expect(behindStars(seen, '$whole')!.first, 'short-1');
        }
      });
    }

    for (final query in [
      ...['keyword=garden', 'author=ana', 'monkey=banana', 'tokens=5'],
      ...['design=new', 'keys=5', 'authors=ana&team=blue', 'token=', 'q=key'],
    ]) {
      test('not $query', () {
        final url = Uri.parse('https://m.example/mcp?$query');
        expect(shownAddress(url), url);
      });
    }
  });

  group('stars that somebody left in an address', () {
    const whole = 'https://m.example/s/one/mcp?key=two';
    final shown = Uri.parse('https://m.example/s/***/mcp?key=***');

    for (final (typed, expected) in [
      ('$shown', whole),
      (
        'https://m.example/s/***/sse?key=***',
        'https://m.example/s/one/sse?key=two',
      ),
      // Nobody can say which of them is left.
      ('https://m.example/s/***/mcp', 'https://m.example/s/***/mcp'),
      // Another server gets nothing.
      (
        'https://x.example/s/***/mcp?key=***',
        'https://x.example/s/***/mcp?key=***',
      ),
      (
        'http://m.example/s/***/mcp?key=***',
        'http://m.example/s/***/mcp?key=***',
      ),
      (
        'https://m.example/s/new/mcp?key=new',
        'https://m.example/s/new/mcp?key=new',
      ),
    ]) {
      test(typed, () {
        final filled = withoutStars(
          Uri.parse(typed),
          shown: shown,
          whole: whole,
        );
        expect('$filled', expected);
      });
    }

    test('never turn into another host', () {
      const whole = 'https://m.example/@owner/mcp?key=two';
      for (final (shown, typed) in [
        ('https://***', 'https://***.x.example/'),
        ('https://m.ex***', 'https://m.ex***/mcp'),
        ('https://***/@***', 'https://***/@***'),
      ]) {
        final filled = withoutStars(
          Uri.parse(typed),
          shown: Uri.parse(shown),
          whole: whole,
        );
        expect([
          Uri.parse(whole).host,
          Uri.parse(typed).host,
        ], contains(filled.host));
      }
    });

    test('mean nothing for an address that does not fit', () {
      expect(behindStars(shown, 'https://m.example/other?key=two'), isNull);
      expect(behindStars(shown, whole), ['one', 'two']);
    });
  });
}
