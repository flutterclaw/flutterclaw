import 'dart:math';

import '../net/host_name.dart';

/// An address the way it is compared with others.
///
/// What says the same to a server is the same here: `http` and `https`, capital
/// letters in the host, the usual port, a `www.` in front, one slash or `.git`
/// at the end, and letters written as percent codes without need. Everything
/// else that a server can tell apart stays different, because it could carry a
/// message.
final class WebAddress {
  const WebAddress._(this.site, this.text, this.ends, this._path);

  /// Null when [url] names no host.
  static WebAddress? of(Uri url) {
    if (url.host.isEmpty) return null;
    final site = siteOf(url);
    final isWeb = url.isScheme('https') || url.isScheme('http');
    var path = url.path;
    if (path.endsWith('/')) path = path.substring(0, path.length - 1);
    if (path.endsWith('.git')) path = path.substring(0, path.length - 4);
    final begin = '${isWeb ? '' : '${url.scheme}://'}$site';
    final page = '$begin${path.isEmpty ? '/' : path}';
    final query = url.hasQuery ? '$page?${url.query}' : page;
    final whole = url.hasFragment ? '$query#${url.fragment}' : query;
    // A name before the host belongs to all of it.
    if (url.userInfo.isNotEmpty) {
      final text = '${url.userInfo}@$whole';
      return WebAddress._(site, text, [text.length], text.length);
    }
    return WebAddress._(site, whole, [
      begin.length + 1,
      for (var i = begin.length + 1; i < page.length; i++)
        if (page.codeUnitAt(i) == _slash) i,
      if (page.length > begin.length + 1) page.length,
      for (var i = page.length; i < query.length; i++)
        if (query.codeUnitAt(i) == _and) i,
      if (url.hasQuery) query.length,
      if (url.hasFragment) whole.length,
    ], begin.length);
  }

  /// The host in the letters that go over the network, without `www.`, and the
  /// port unless it is the usual one.
  static String siteOf(Uri url) {
    var host = asciiHost(url.host).toLowerCase();
    if (host.endsWith('.')) host = host.substring(0, host.length - 1);
    if (host.startsWith('www.') && host.lastIndexOf('.') > 3) {
      host = host.substring(4);
    }
    if (host.contains(':')) host = '[$host]';
    return url.hasPort ? '$host:${url.port}' : host;
  }

  final String site;
  final String text;

  /// Lengths of [text] that are addresses as well: the start page, each folder,
  /// the page without some of its last parameters, and all of it.
  final List<int> ends;

  /// Where the path begins.
  final int _path;

  /// Where that begins which is more than the site.
  int get start => ends.length == 1 && ends.single == _path ? 0 : ends.first;

  static const int _slash = 0x2f;
  static const int _and = 0x26;
}

/// Whoever [site] belongs to, by its name: `a.b.example.co.uk` is `example.co.uk`.
/// They have every name below it, and each of them tells their server what stands
/// in it. Sites that share a name with others, as those of a host for pages do,
/// count as one here.
String ownerOf(String site) {
  final host = site.replaceFirst(RegExp(r':\d+$'), '');
  final labels = host.split('.');
  if (host.startsWith('[') || int.tryParse(labels.last) != null) return host;
  final isBelowCountry =
      labels.length > 2 &&
      labels.last.length == 2 &&
      _belowCountries.contains(labels[labels.length - 2]);
  final length = isBelowCountry ? 3 : 2;
  return labels.skip(max(0, labels.length - length)).join('.');
}

/// What stands between a name and the ending of its country in many of them, as in
/// `co.uk`. One that is missing here only has more sites count as one, but any
/// other name there is somebody's own: `abc.io` has all names below it.
const Set<String> _belowCountries = {
  'ac',
  'asso',
  'co',
  'com',
  'edu',
  'go',
  'gob',
  'gouv',
  'gov',
  'govt',
  'gub', //
  'gv', 'idv', 'ltd', 'mil', 'ne', 'net', 'nhs', 'nom', 'or', 'org', 'plc', //
  'sch', 'web', //
};

/// Turns addresses into numbers, so that thousands of them take little space.
///
/// They differ from process to process: nobody who writes a page can look for
/// two addresses with the same number.
final class AddressNumbers {
  AddressNumbers([Random? random])
    : _start = _randomStart(random ?? Random.secure());

  static int _randomStart(Random random) =>
      random.nextInt(1 << 32) << 31 ^ random.nextInt(1 << 32);

  final int _start;

  /// One number for each of [WebAddress.ends].
  List<int> ofEnds(WebAddress address) {
    final numbers = <int>[];
    var state = _start;
    var at = 0;
    for (final end in address.ends) {
      for (; at < end; at++) {
        state = _next(state, address.text.codeUnitAt(at));
      }
      numbers.add(_finished(state));
    }
    return numbers;
  }

  /// One number for each way to leave out a number of up to three digits, which
  /// the pages of a list have in common. A fragment does not count.
  List<int> ofPages(WebAddress address) {
    final text = address.text.split('#').first;
    final runs = <(int, int)>[];
    for (var i = address._path; i < text.length; i++) {
      final unit = text.codeUnitAt(i);
      if (unit == _percent) {
        i += 2;
      } else if (_isDigit(unit)) {
        final start = i;
        while (i < text.length && _isDigit(text.codeUnitAt(i))) {
          i++;
        }
        if (i - start <= _maxDigits) runs.add((start, i));
        i--;
      }
    }
    return [
      for (final (start, end) in runs.skip(max(0, runs.length - _maxRuns)))
        _without(text, start, end),
    ];
  }

  int _without(String text, int start, int end) {
    var state = _start;
    for (var i = 0; i < text.length; i++) {
      if (i == start) state = _next(state, _gap);
      if (i < start || i >= end) state = _next(state, text.codeUnitAt(i));
    }
    return _finished(state);
  }

  static bool _isDigit(int unit) => unit >= 0x30 && unit <= 0x39;

  static int _next(int state, int unit) => (state ^ unit) * 0x100000001b3;

  /// Small enough to be kept without an object of its own.
  static int _finished(int state) {
    final mixed = (state ^ (state >>> 29)) * 0x2545f4914f6cdd1d;
    return (mixed ^ (mixed >>> 32)) >>> 2;
  }

  static const int _maxDigits = 3;

  /// More numbers than addresses of pages have.
  static const int _maxRuns = 6;
  static const int _percent = 0x25;

  /// Stands for the number and is in no address.
  static const int _gap = 0;
}
