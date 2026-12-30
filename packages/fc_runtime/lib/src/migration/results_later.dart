import 'dart:async';
import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../api/event.dart';
import '../api/principal.dart';
import '../api/prompt.dart';
import '../api/refusal.dart';
import '../api/runtime.dart';
import '../kernel/kernel.dart';
import '../services/delivery/owners_chat.dart';
import 'results_chat.dart';

final Logger _log = Logger('fc.migration');

/// Results of routines that version 1 sent into chats of which the update could
/// not tell which one is the user's. They are in the app until that is known:
///
/// - who is in a chat of Discord or Slack, with its next message, and with which
///   other id somebody writes on Signal or WhatsApp,
/// - which of several people is the user, when they have said it,
/// - who can read the chat on WhatsApp, once it is linked again.
final class ResultsLater {
  ResultsLater._(this._kernel, this._chats, this._revisions);

  /// Null when nothing waits.
  static ResultsLater? of(Kernel kernel) {
    final json = tryDecodeJsonObject(kernel.store.meta.read(key));
    if (json == null) return null;
    return ResultsLater._(
      kernel,
      // The first builds with this knew only one.
      [
        for (final chat in [?json.object('target'), ...json.objects('chats')])
          DeliveryTarget.fromJson(chat),
      ],
      {
        for (final MapEntry(:key, :value)
            in (json.object('routines') ?? const {}).entries)
          if (value is int) key: value,
      },
    );
  }

  /// Where it is in `state.db`.
  static const String key = 'migration.results';

  /// What to store there, or null when nothing has to wait. [chats] are as for
  /// [chatForResults]. [routines] are by their ids with their revisions: one
  /// that somebody has changed since is theirs.
  static String? textOf(
    List<DeliveryTarget> chats,
    Map<String, int> routines,
  ) => chats.isEmpty || routines.isEmpty
      ? null
      : jsonEncode({
          'chats': [for (final chat in chats) chat.toJson()],
          'routines': routines,
        });

  final Kernel _kernel;
  final List<DeliveryTarget> _chats;
  final Map<String, int> _revisions;
  StreamSubscription<void>? _events;

  /// Looks now, and whenever something may have become known.
  void start() {
    _events = _kernel.events.stream
        .where(_mayTell)
        .listen((_) => unawaited(_look()));
    unawaited(_look());
  }

  void stop() {
    unawaited(_events?.cancel());
    _events = null;
  }

  /// Whether the settings of a messenger have changed, or there is a new message
  /// in one of the chats.
  bool _mayTell(RuntimeEvent event) => switch (event) {
    CatalogChanged(:final catalog) => catalog == Catalog.channels,
    TurnStarted(:final sessionId) => switch (_kernel.sessions.find(sessionId)) {
      final session? => _chats.any(
        (chat) =>
            chat.channel == session.source && chat.chatId == session.chatId,
      ),
      null => false,
    },
    _ => false,
  };

  Future<void> _look() async {
    if (_events == null) return;
    final waiting = [
      for (final MapEntry(key: id, value: revision) in _revisions.entries)
        if (_kernel.cron.find(id) case final job?
            when job.revision == revision && job.deliver == null)
          job,
    ];
    final chat = waiting.isEmpty ? null : _find();
    if (waiting.isNotEmpty && chat == null) return;
    stop();
    for (final job in waiting) {
      try {
        await _kernel.cron.save(
          job.copyWith(deliver: chat),
          by: Principal.system,
        );
      } on RuntimeRefusal catch (error) {
        _log.warning('The results of a routine stay in the app: $error');
      }
    }
    // What is left is done after the next start.
    if (_kernel.phase == RuntimePhase.stopped) return;
    _kernel.store.meta.write(key, null);
  }

  DeliveryTarget? _find() {
    final known = <(String, String), Set<String>>{};
    return chatForResults(
      _chats,
      channels: _kernel.config.snapshot.values.object('channels') ?? const {},
      isWith: (chat, person) => known
          .putIfAbsent((chat.channel, person), () => _chatsWith(chat, person))
          .contains(chat.chatId),
    );
  }

  /// The ids of the private chats with [person] on the messenger of [chat].
  Set<String> _chatsWith(DeliveryTarget chat, String person) => {
    ...idsOn(_kernel, chat.channel, people: {person}),
    ?ownersChat(_kernel, chat.channel, among: {person})?.chatId,
  };
}
