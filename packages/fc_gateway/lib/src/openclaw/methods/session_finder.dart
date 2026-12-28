import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../wire/errors.dart';
import '../wire/hub.dart';
import '../wire/params.dart';
import '../wire/session_book.dart';
import '../wire/session_keys.dart';
import 'method_table.dart';

/// Answers `sessions.resolve`: finds a conversation by one of its names.
final class SessionFinder {
  const SessionFinder(this._hub);

  final OpenClawHub _hub;

  static const List<String> _names = ['key', 'sessionId', 'label', 'shortId'];

  /// How many conversations are read at a time.
  static const int _page = 500;

  /// More than this no client lets anybody choose from.
  static const int _maxCandidates = 10;

  SessionBook get _book => _hub.relay.book;

  JsonMap resolve(MethodCall call) {
    final params = call.params;
    final given = [
      for (final name in _names)
        if ((params.str(name)?.trim() ?? '').isNotEmpty) name,
      if (params.object('reference') != null) 'reference',
    ];
    if (params.has('slugHint') && !given.contains('shortId')) {
      throw const OpenClawError.invalid('slugHint requires shortId');
    }
    if (given.length != 1) {
      throw OpenClawError.invalid(
        given.isEmpty
            ? 'Either key, sessionId, label, shortId, or reference is required'
            : 'Provide either key, sessionId, label, shortId, or reference '
                  '(not multiple)',
      );
    }
    final agentId = agentFilter(call.runtime, params.str('agentId', min: 1));
    if (params.object('reference') case final reference?) {
      return _byReference(params, reference, agentId);
    }
    final name = params.requireStr(given.single).trim();
    return switch (given.single) {
      'key' => _only(
        params,
        name,
        _known(_book.target(name, agentId: agentId)),
      ),
      'sessionId' => _only(params, name, _known(_book.targetOfId(name))),
      'label' => _byLabel(params, name, agentId),
      _ => _byShortId(params, name, agentId),
    };
  }

  JsonMap _byLabel(Params params, String label, String? agentId) {
    final matches = [
      for (final session in _all(agentId, archived: false))
        if (session.title == label) _book.targetOf(session),
    ];
    if (matches.length > 1) {
      final keys = matches.map((match) => match.key).join(', ');
      throw OpenClawError.invalid(
        'Multiple sessions found with label: $label ($keys)',
      );
    }
    return matches.isEmpty
        ? _missing(params, label, by: ' with label')
        : _found(matches.single);
  }

  /// The addresses of the Control UI end with the start of the id in a key, and
  /// before it stands what the chat was called.
  JsonMap _byShortId(Params params, String text, String? agentId) {
    if (!_hexadecimal.hasMatch(text)) {
      throw const OpenClawError.invalid(
        'shortId must be 8-32 hexadecimal characters',
      );
    }
    final id = text.toLowerCase();
    final matches = [
      for (final session in _all(agentId))
        if (_idIn(_book.keyOf(session)).startsWith(id)) _named(session),
    ];
    final hint = params.str('slugHint')?.trim() ?? '';
    final closer = [
      for (final match in matches)
        if (hint.isNotEmpty && _slug(match['displayName']) == hint) match,
    ];
    return _oneOf(params, closer.isEmpty ? matches : closer, id);
  }

  /// A key that may be only the name of a chat.
  JsonMap _byReference(Params params, Params reference, String? agentId) {
    final key = reference.requireStr('key').trim();
    final exact = _known(_book.target(key, agentId: agentId))?.record;
    if (exact != null) return {'ok': true, ..._named(exact)};
    final slug = reference.str('slug')?.trim() ?? '';
    return _oneOf(params, [
      if (slug.isNotEmpty)
        for (final session in _all(agentId))
          if (_idIn(_book.keyOf(session)).isNotEmpty)
            if (_named(session) case final match
                when _slug(match['displayName']) == slug)
              match,
    ], key);
  }

  Iterable<SessionRecord> _all(String? agentId, {bool? archived}) sync* {
    for (var offset = 0; ; offset += _page) {
      final page = _hub.context.runtime.sessions.list(
        SessionQuery(
          agentId: agentId,
          archived: archived,
          limit: _page,
          offset: offset,
        ),
      );
      yield* page.sessions;
      if (page.sessions.length < _page) return;
    }
  }

  static SessionTarget? _known(SessionTarget? target) =>
      target?.record == null ? null : target;

  JsonMap _only(Params params, String name, SessionTarget? target) =>
      target == null ? _missing(params, name) : _found(target);

  JsonMap _oneOf(Params params, List<JsonMap> matches, String name) =>
      switch (matches) {
        [] => _missing(params, name),
        [final match] => {'ok': true, ...match},
        _ => {'ok': false, 'candidates': matches.take(_maxCandidates).toList()},
      };

  static JsonMap _missing(Params params, String name, {String by = ''}) =>
      params.flag('allowMissing')
      ? const {'ok': false}
      : throw OpenClawError.invalid('No session found$by: $name');

  static JsonMap _found(SessionTarget target) => {
    'ok': true,
    'key': target.key,
    'agentId': target.agentId,
  };

  JsonMap _named(SessionRecord session) => {
    'key': _book.keyOf(session),
    'agentId': session.agentId,
    'displayName': ?_hub.relay.rows.row(session)['displayName'],
  };

  static final RegExp _hexadecimal = RegExp(
    r'^[0-9a-f]{8,32}$',
    caseSensitive: false,
  );

  static final RegExp _uuid = RegExp(
    r'([0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})$',
    caseSensitive: false,
  );

  /// The UUID at the end of [key], without its hyphens. Empty when it has none.
  static String _idIn(String key) =>
      _uuid.firstMatch(key)?[1]?.toLowerCase().replaceAll('-', '') ?? '';

  /// What the Control UI makes of a name for an address.
  static String _slug(Object? name) {
    final words = '${name ?? ''}'
        .toLowerCase()
        .replaceAll(RegExp('[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    // What could be read as an id is no word.
    final slug = RegExp('^.*[g-z][a-z0-9]*').stringMatch(words) ?? '';
    return (slug.length > 48 ? slug.substring(0, 48) : slug).replaceAll(
      RegExp(r'-+$'),
      '',
    );
  }
}
