import 'dart:convert';

import 'package:fc_core/fc_core.dart';

/// The page that shows [code] and waits for the owner of the phone. [handle] is
/// the secret with which it asks for the outcome.
HttpReply signInPage({
  required Phrases say,
  required String deviceName,
  required String code,
  required String handle,
}) {
  final nonce = randomToken(16);
  final script =
      '''
const text = ${_js({'approved': say('You are signed in. You can close this window.'), 'denied': say('The sign-in was refused on the phone.'), 'expired': _expired(say)})};
const card = document.querySelector('main'), note = document.querySelector('#note');
const end = (state) => { card.dataset.state = state; note.textContent = text[state]; };
(async () => {
  for (let failures = 0; failures < 60;) {
    try {
      const reply = await fetch('/auth/native/wait?page=$handle', {cache: 'no-store'});
      const step = await reply.json();
      failures = 0;
      if (step.status === 'waiting') continue;
      end(step.status);
      if (step.location) location.replace(step.location);
      return;
    } catch (_) {
      failures++;
      await new Promise((done) => setTimeout(done, 2000));
    }
  }
})();
''';
  final title = _signIn(say);
  return _page(
    say: say,
    title: title,
    nonce: nonce,
    script: script,
    refresh: 3,
    body:
        '''
<h1>${_html(title)}</h1>
<p class="code" aria-label="${code.split('').join(' ')}">$code</p>
<p>${_html(say('Open FlutterClaw on {device} and choose this number.', {'device': deviceName}))}</p>
<p id="note" role="status">${_html(say('Waiting for the phone…'))}</p>
''',
  );
}

/// The page for a request that is unknown or too old.
HttpReply expiredPage(Phrases say) => _page(
  say: say,
  title: _signIn(say),
  nonce: randomToken(16),
  status: 410,
  state: 'expired',
  body: '<p id="note">${_html(_expired(say))}</p>',
);

String _signIn(Phrases say) => say('Is this you?');

String _expired(Phrases say) =>
    say('This request has expired. Start again from your app.');

/// What somebody sees who opens the address of the phone in a browser.
///
/// [text] says how to connect. Without it, that is how Hermes does.
HttpReply landingPage({
  required Phrases say,
  required String deviceName,
  String? text,
}) {
  final title = say('This is {device}', {'device': deviceName});
  final said =
      text ??
      say(
        'This phone is a FlutterClaw server, and its agents live here. To talk '
        'to them, add this address as a machine in Hermes Desktop or in '
        'FlutterClaw on another device.',
      );
  return _page(
    say: say,
    title: title,
    nonce: randomToken(16),
    body: '<h1>${_html(title)}</h1><p>${_html(said)}</p>',
  );
}

HttpReply _page({
  required Phrases say,
  required String title,
  required String nonce,
  required String body,
  String? script,
  String state = 'waiting',
  int status = 200,
  int? refresh,
}) => HttpReply.text(
  '''
<!doctype html>
<html lang="${_html(say.language)}"${say.isRightToLeft ? ' dir="rtl"' : ''}>
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex">
<title>${_html(title)} · FlutterClaw</title>
${refresh == null ? '' : '<noscript><meta http-equiv="refresh" content="$refresh"></noscript>'}
<style nonce="$nonce">$_style</style>
</head>
<body>
<main data-state="$state">
<svg viewBox="0 0 48 48" width="56" height="56" aria-hidden="true"><defs><linearGradient id="g" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#3fa9ff"/><stop offset=".5" stop-color="#7a5cff"/><stop offset="1" stop-color="#f03fb4"/></linearGradient></defs><circle cx="24" cy="24" r="22" fill="url(#g)"/></svg>
$body
</main>
${script == null ? '' : '<script nonce="$nonce">$script</script>'}
</body>
</html>
''',
  status: status,
  contentType: 'text/html; charset=utf-8',
  headers: {
    'content-security-policy':
        "default-src 'none'; style-src 'nonce-$nonce'; "
        "script-src 'nonce-$nonce'; connect-src 'self'; base-uri 'none'; "
        "form-action 'none'; frame-ancestors 'none'",
  },
);

String _html(String text) => const HtmlEscape().convert(text);

/// JSON that is safe inside a script element.
String _js(Object value) => jsonEncode(value).replaceAll('<', r'\u003c');

const String _style = '''
:root{color-scheme:light dark;--page:#f4f4f8;--card:#fff;--text:#16161d;--soft:#5b5b6b;--line:#e3e3ec;--accent:#5b45e0}
@media (prefers-color-scheme:dark){:root{--page:#0c0c14;--card:#16161f;--text:#f2f2f7;--soft:#a5a5b8;--line:#2a2a38;--accent:#a99bff}}
*{box-sizing:border-box;margin:0}
body{min-height:100vh;display:grid;place-items:center;padding:24px;background:var(--page);color:var(--text);font:17px/1.5 system-ui,-apple-system,"Segoe UI",Roboto,sans-serif}
main{width:100%;max-width:420px;padding:40px 32px;border:1px solid var(--line);border-radius:28px;background:var(--card);text-align:center;display:grid;gap:16px;justify-items:center}
h1{font-size:26px;line-height:1.2;letter-spacing:-.01em;text-wrap:balance}
p{color:var(--soft);text-wrap:pretty}
.code{font-size:88px;line-height:1.1;font-weight:700;letter-spacing:.02em;color:var(--text);font-variant-numeric:tabular-nums}
#note{font-size:15px;color:var(--accent);font-weight:600}
svg{animation:breathe 3.2s ease-in-out infinite}
main:not([data-state=waiting]) .code,main:not([data-state=waiting]) h1,main:not([data-state=waiting]) h1~p:not(#note){display:none}
main:not([data-state=waiting]) svg{animation:none}
@keyframes breathe{50%{transform:scale(1.08)}}
@media (prefers-reduced-motion:reduce){svg{animation:none}}
''';

/// A short description of a browser from its `User-Agent`, such as "Chrome on
/// macOS". Empty when nothing is recognised.
String describeBrowser(String? userAgent, Phrases say) {
  final agent = userAgent ?? '';
  String? first(Map<String, String> marks) {
    for (final entry in marks.entries) {
      if (agent.contains(entry.key)) return entry.value;
    }
    return null;
  }

  final system = first(const {
    'iPhone': 'iPhone',
    'iPad': 'iPad',
    'Android': 'Android',
    'Windows': 'Windows',
    'Mac OS X': 'macOS',
    'Macintosh': 'macOS',
    'CrOS': 'ChromeOS',
    'Linux': 'Linux',
  });
  final browser = first(const {
    'Edg': 'Edge',
    'OPR/': 'Opera',
    'Firefox/': 'Firefox',
    'FxiOS/': 'Firefox',
    'CriOS/': 'Chrome',
    'Chrome/': 'Chrome',
    'Safari/': 'Safari',
  });
  return browser == null || system == null
      ? browser ?? system ?? ''
      : say('{browser} on {system}', {'browser': browser, 'system': system});
}
