import 'dart:convert';

import 'package:meta/meta.dart';

/// The hosts that a card called [site] means: it leaves out the `www.`.
String _hosts(String site) =>
    '(location.host === ${jsonEncode(site)} || '
    'location.host === ${jsonEncode('www.$site')})';

/// [script] for the start of every document, where it does nothing outside of
/// [site].
String onlyAt(String site, String script) =>
    'if ${_hosts(site)} {\n(() => {\n$script\n})();\n}';

/// A script for the start of every document that puts [items] in the place of
/// all that the site [origin] keeps in `localStorage`, if the answer to [question]
/// is [goAhead]. It asks because all pages share that store, and only one
/// document of all may do it.
///
/// Not in a frame, which has a store of its own there.
String puttingBack(
  String origin,
  Map<String, String> items, {
  required String question,
}) {
  final pairs = [
    for (final MapEntry(:key, :value) in items.entries) [key, value],
  ];
  return '''
if (window === window.top && location.origin === ${jsonEncode(origin)}) {
(() => {
  try {
    if (prompt(${jsonEncode(question)}) !== ${jsonEncode(goAhead)}) return;
    localStorage.clear();
    for (const [name, value] of ${jsonEncode(pairs)}) localStorage.setItem(name, value);
  } catch (_) {}
})();
}''';
}

/// See [puttingBack].
const String goAhead = 'yes';

/// The body of a function that runs [script], the body of an async function,
/// and gives back what it returns as text.
///
/// The page can have become another one since somebody looked, so the script
/// looks at it as well.
String answering(String site, String script) =>
    '''
if (!${_hosts(site)}) return { isElsewhere: true };
try {
const answer = await (async () => {
$script
})();
let text = answer === undefined || answer === null ? '' : answer;
if (typeof text !== 'string') text = JSON.stringify(text, null, 1);
return { text: String(text).slice(0, 1000000) };
} catch (error) {
return { error: String(error).slice(0, 1000) };
}''';

/// Where a page is told to be.
@immutable
final class PagePlace {
  const PagePlace({
    required this.latitude,
    required this.longitude,
    required this.accuracy,
  });

  final double latitude;
  final double longitude;
  final double accuracy;

  /// Answers the page in place of the phone, which tells no page where it is.
  String get script =>
      '''
const given = {
  getCurrentPosition: (done) => void setTimeout(() => done(place())),
  watchPosition: (done) => {
    setTimeout(() => done(place()));
    return 1;
  },
  clearWatch: () => {},
};
const place = () => ({
  coords: {
    latitude: $latitude, longitude: $longitude, accuracy: $accuracy,
    altitude: null, altitudeAccuracy: null, heading: null, speed: null,
  },
  timestamp: Date.now(),
});
Object.defineProperty(Navigator.prototype, 'geolocation', { get: () => given, configurable: true });
if (window.Permissions) {
  const ask = Permissions.prototype.query;
  Permissions.prototype.query = function (what) {
    return what && what.name === 'geolocation'
      ? Promise.resolve({ state: 'granted', name: 'geolocation', onchange: null, addEventListener() {}, removeEventListener() {} })
      : ask.call(this, what);
  };
}''';
}
