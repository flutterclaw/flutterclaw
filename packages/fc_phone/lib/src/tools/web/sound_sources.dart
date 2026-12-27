import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../support/tool_error.dart';
import 'web_addresses.dart';

/// Finds the address sound comes from in the end.
typedef SoundFinder = Future<Uri> Function(Uri address, CancelToken cancel);

/// Follows an address to where its sound is, before the player of the system
/// gets it. That one follows every redirect without asking anybody, also into
/// the network at home.
///
/// Every step is checked and connected to like a request of the web tools. What
/// is left: the player looks the name up again, and a server can answer it in
/// another way than it answered us.
final class SoundSources {
  SoundSources(this._addresses, {SafeHttp? http}) : _http = http ?? SafeHttp();

  static const int _maxRedirects = 5;
  static const int _maxPlaylist = 256 * 1024;
  static const int _maxServers = 20;

  final WebAddresses _addresses;
  final SafeHttp _http;

  /// The address after all redirects. Throws a [PhoneToolError] when one of
  /// them, or an entry of a playlist, may not be loaded.
  Future<Uri> find(Uri address, CancelToken cancel) async {
    var current = address;
    for (var hop = 0; hop <= _maxRedirects; hop++) {
      await _check(current, from: hop == 0 ? null : address);
      final SafeHttpResponse response;
      try {
        response = await _http.send(
          'GET',
          current,
          cancel: cancel,
          headers: const {'accept': '*/*'},
          followRedirects: false,
          reach: _addresses.isAllowedByUser(current.host, current.port)
              ? ConfiguredReach(current)
              : const PublicReach(),
        );
      } on SafeHttpException catch (error) {
        throw PhoneToolError(error.message);
      }
      final location = response.header('location');
      if (_redirects.contains(response.status) && location != null) {
        response.discard();
        current = _next(current, location);
        continue;
      }
      if (!response.isOk) {
        response.discard();
        throw PhoneToolError(
          '${current.host} has nothing to play there, it answers with the '
          'error ${response.status}.',
        );
      }
      if (_isPlaylist(current, response.mimeType)) {
        await _checkEntries(current, response);
      } else {
        // Radio goes on for ever, and the player asks for it again anyway.
        response.discard();
      }
      return current;
    }
    throw PhoneToolError('${address.host} redirects too often.');
  }

  void close() => _http.close();

  /// Refuses [address] unless it is a page of the web that may be loaded.
  Future<void> _check(Uri address, {Uri? from}) async {
    final refusal = switch (address) {
      Uri(scheme: 'http' || 'https') when address.userInfo.isEmpty =>
        await _addresses.refusalOf(address),
      _ => 'Only plain http and https addresses can be played.',
    };
    if (refusal == null) return;
    throw PhoneToolError(
      from == null
          ? refusal
          : '${from.host} leads on to ${_shown(address)}, which cannot be '
                'played. $refusal',
    );
  }

  static Uri _next(Uri current, String location) {
    try {
      return current.resolve(location);
    } on FormatException {
      throw PhoneToolError('${current.host} redirects to a broken address.');
    }
  }

  static bool _isPlaylist(Uri address, String type) =>
      _playlistTypes.contains(type) ||
      RegExp(r'\.(?:m3u8?|pls)$').hasMatch(address.path.toLowerCase());

  /// The player loads what a playlist names. Lists inside of it are not looked
  /// into.
  Future<void> _checkEntries(Uri address, SafeHttpResponse response) async {
    final String text;
    try {
      final (:bytes, :wasCut) = await response.read(maxBytes: _maxPlaylist);
      if (wasCut) throw const PhoneToolError('This playlist is too long.');
      text = utf8.decode(bytes, allowMalformed: true);
    } on SafeHttpException catch (error) {
      throw PhoneToolError(error.message);
    }
    final servers = <String>{};
    for (final entry in _entriesOf(text)) {
      final next = _next(address, entry);
      // A key or a beginning that is written into the list itself.
      if (next.scheme == 'data') continue;
      if (!servers.add('${next.scheme} ${next.authority}')) continue;
      if (servers.length > _maxServers) {
        throw const PhoneToolError('This playlist names too many servers.');
      }
      await _check(next, from: address);
    }
  }

  static Iterable<String> _entriesOf(String text) sync* {
    for (final line in const LineSplitter().convert(text)) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      if (_plsEntry.firstMatch(trimmed) case final match?) {
        yield match[1]!;
      } else if (trimmed.startsWith('#')) {
        yield* _attribute.allMatches(trimmed).map((match) => match[1]!);
      } else if (!_plsOther.hasMatch(trimmed)) {
        yield trimmed;
      }
    }
  }

  /// `File1=http://…` of a pls file, and its other lines.
  static final RegExp _plsEntry = RegExp(
    r'^File\d+\s*=\s*(.+)$',
    caseSensitive: false,
  );
  static final RegExp _plsOther = RegExp(
    r'^(?:\[playlist\]|(?:Title|Length)\d+\s*=.*|(?:NumberOfEntries|Version)\s*=.*)$',
    caseSensitive: false,
  );

  /// Keys, other languages and beginnings of an HLS list.
  static final RegExp _attribute = RegExp('URI="([^"]+)"');

  static String _shown(Uri address) {
    final host = address.host;
    if (host.isEmpty) return 'an address that is not of the web';
    return host.length > 100 ? 'another server' : host;
  }

  static const Set<int> _redirects = {301, 302, 303, 307, 308};
  static const Set<String> _playlistTypes = {
    'application/vnd.apple.mpegurl',
    'application/x-mpegurl',
    'application/mpegurl',
    'audio/mpegurl',
    'audio/x-mpegurl',
    'audio/x-scpls',
  };
}
