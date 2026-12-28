import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_openclaw/fc_openclaw.dart';
import 'package:logging/logging.dart';

import '../../api/timeline.dart';
import '../../api/trouble.dart';
import '../../timeline/side_book.dart';
import '../../timeline/side_books.dart';
import '../openclaw_core.dart';
import '../openclaw_errors.dart';

final _log = Logger('client.openclaw.sides');

/// Questions beside the chats of a gateway: `/btw`, or `/side`.
///
/// They go to the gateway like messages, but around the outbox: the transcript
/// never has them, so nobody could tell later whether one has arrived. The
/// answer comes once, to those who are connected at that moment.
final class SideQuestions {
  SideQuestions(
    this._core, {
    required this._onSettled,
    required this._itemsBeside,
  }) : _books = SideBooks(_core.setup.clock) {
    _unbind = _core.onGateway(_bind);
  }

  static final RegExp _command = RegExp(
    r'^/(?:btw|side)(?::\s*|\s+|$)',
    caseSensitive: false,
  );

  final OpenClawCore _core;

  /// Called when nothing is waited for any more.
  final void Function() _onSettled;

  /// The items of the session [key] without the message [runId], if they are
  /// loaded.
  final List<TimelineItem>? Function(String key, String runId) _itemsBeside;
  final SideBooks _books;
  late final void Function() _unbind;
  StreamSubscription<LinkEvent>? _events;
  StreamSubscription<ConnectionStatus>? _statuses;

  /// What [line] asks beside the chat, which can be nothing yet. Null if it is
  /// something else.
  static String? questionIn(String line) {
    final text = line.trim();
    final command = _command.matchAsPrefix(text);
    return command == null ? null : text.substring(command.end).trim();
  }

  bool get isWaiting => _books.isWaiting;

  /// Whether [runId] is a question beside the session [key].
  bool has(String key, String? runId) =>
      runId != null && (_books.known(key)?.has(runId) ?? false);

  /// What was asked beside the session [key].
  SideBook of(String key) => _books.of(key);

  /// Asks [question] beside the session [key], once. What becomes of it is told
  /// in the chat. Throws a [Trouble] when there is no connection. [items] are
  /// those of the chat, if it is loaded.
  void ask(String key, String question, {List<TimelineItem>? items}) {
    final gateway = _core.reachable;
    final book = of(key);
    final runId = newUuid();
    final id = book.begin(
      SideKind.question,
      question,
      items: items,
      name: runId,
    );
    unawaited(
      gateway.connection
          .request(
            'chat.send',
            params: {
              'sessionKey': key,
              'message': '/btw $question',
              'idempotencyKey': runId,
            },
            isIdempotent: true,
            timeout: const Duration(seconds: 60),
          )
          .then<void>(
            (_) {},
            onError: (Object error) => book.ended(id, switch (error) {
              GatewayRejected() ||
              RequestTooLarge() => SideFailed(openClawTrouble(error)),
              // It may have arrived.
              _ => const SideLost(),
            }),
          ),
    );
  }

  /// The outbox has sent [question] beside the session [key] as the message
  /// [runId], because it has a file or begins the chat.
  void sent(String key, String question, {required String runId}) {
    // The answer can be faster.
    if (has(key, runId)) return;
    of(key).begin(
      SideKind.question,
      question,
      items: _itemsBeside(key, runId),
      name: runId,
    );
    // It can have been answered while there was no connection.
    unawaited(_check());
  }

  /// Takes the answer to a question that was asked elsewhere, beside a chat with
  /// [items].
  void take(ChatSideResult result, {List<TimelineItem>? items}) {
    final RunScope(:runId, :sessionKey) = result.scope;
    if (sessionKey == null) return;
    final text = result.text.trim();
    of(sessionKey).told(
      SideKind.question,
      runId,
      result.isError ? _failed(text) : SideAnswered(text),
      ask: result.question,
      items: items,
    );
  }

  void _bind(OpenClawOperator? gateway) {
    unawaited(_events?.cancel());
    unawaited(_statuses?.cancel());
    _events = gateway?.connection.events.listen(_onEvent);
    _statuses = gateway?.connection.statusChanges.listen((status) {
      if (status is ConnectionReady) unawaited(_check());
    });
    if (gateway != null) return;
    for (final key in _books.waiting) {
      of(key).lose();
    }
  }

  void _onEvent(LinkEvent received) {
    final event = received.event;
    if (event.name != 'chat' && event.name != 'chat.side_result') return;
    final key = event.data.str('sessionKey');
    if (key == null || !has(key, event.data.str('runId'))) return;
    final told = ChatEvent.tryParse(event.data);
    if (told == null) return;
    if (told is ChatSideResult) {
      take(told);
    } else if (_endOf(told) case final end?) {
      // A gateway that cannot take it for a question says so like this.
      of(key).told(SideKind.question, told.scope.runId, end, items: null);
    }
    if (!isWaiting) _onSettled();
  }

  static SideState? _endOf(ChatEvent event) => switch (event) {
    ChatEnded(:final message) => SideAnswered(message?.text.trim() ?? ''),
    ChatFailed(:final failure) => _failed(failure.message),
    _ => null,
  };

  static SideFailed _failed(String text) => SideFailed(
    Trouble(TroubleKind.refusedByMachine, detail: redactSecrets(text)),
  );

  /// What was answered while there was no connection is lost. What the gateway
  /// still works on is not.
  Future<void> _check() async {
    for (final key in _books.waiting) {
      final book = of(key);
      final before = book.waitingFor.toSet();
      var running = const <String>[];
      try {
        final row = await _core.reachable.sessions.describe(key);
        running = row?.activeRunIds ?? const [];
      } on GatewayRejected catch (error) {
        _log.info('Asking about a question failed: ${error.error.code}');
      } on Exception {
        // The next connection asks again.
        return;
      }
      book.lose(where: (run) => before.contains(run) && !running.contains(run));
    }
    if (!isWaiting) _onSettled();
  }

  void close() {
    _unbind();
    unawaited(_events?.cancel());
    unawaited(_statuses?.cancel());
    _books.close();
  }
}
