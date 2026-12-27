import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import 'chat_origin.dart';
import 'outlets.dart';
import 'preview_log.dart';
import 'turn_view.dart';

final Logger _log = Logger('fc.channels.presenter');

/// Shows the progress of turns in the chats they came from, and hands the last
/// preview over to the answer.
final class Presenter {
  Presenter(
    this._runtime, {
    required this._origins,
    required this._outlets,
    required this._showsProgress,
    required this._clock,
  }) : _previews = PreviewLog(_runtime.storage);

  final ClawRuntime _runtime;
  final ChatOrigins _origins;
  final Outlets _outlets;
  final bool Function(String channel) _showsProgress;
  final Clock _clock;
  final PreviewLog _previews;

  /// Turns that run, by session.
  final Map<String, TurnView> _views = {};

  /// Answers on their way to the ledger, which sends those of one chat in the
  /// order in which they were written.
  final List<({DeliveryTarget target, String answer, ShownText shown})>
  _expected = [];
  static const int _maxExpected = 50;

  void on(RuntimeEvent event) {
    switch (event) {
      case TurnStarted(:final admissionId, isHidden: false):
        _start(event.sessionId, admissionId)?.start();
      case TextStreamed():
        _views[event.sessionId]?.addText(event);
      case SegmentSealed():
        _views[event.sessionId]?.seal(event);
      case PromptOpened():
        _views[event.sessionId]?.pause();
      case PromptSettled():
        _views[event.sessionId]?.resume();
      case TurnCompleted():
        _end(event);
      default:
        break;
    }
  }

  /// Joins turns that began before the channels were ready.
  void joinRunning() {
    for (final session in _runtime.sessions.active) {
      if (!_origins.isChat(session)) continue;
      final live = _runtime.sessions.snapshot(session.id, messageLimit: 0).live;
      if (live == null) continue;
      _start(session.id, live.admissionId)
        ?..join(live)
        ..start();
    }
  }

  TurnView? _start(String sessionId, String admissionId) {
    final admission = _runtime.prompts.find(admissionId);
    if (admission == null || admission.isHidden) return null;
    final origin = _origins.of(admission);
    if (origin == null || !_showsProgress(origin.channel)) return null;
    return _views[sessionId] = TurnView(
      origin: origin,
      outlets: _outlets,
      previews: _previews,
      clock: _clock,
    );
  }

  void _end(TurnCompleted event) {
    final view = _views.remove(event.sessionId);
    if (view == null) return;
    // Only then the runtime sends exactly this text. After a failure it sends
    // an apology, and after Stop nothing.
    final hasAnswer =
        event.status == TurnStatus.complete &&
        !event.isSilent &&
        event.text.trim().isNotEmpty;
    final shown = view.end(hasAnswer: hasAnswer);
    if (shown == null) return;
    if (_expected.length >= _maxExpected) _expected.removeAt(0);
    _expected.add((
      target: view.origin.target,
      answer: event.text,
      shown: shown,
    ));
  }

  /// The preview that [message] completes. Ask when nothing else is on its way
  /// to that chat.
  ///
  /// From now on it is the answer. If the process ends before [sent], nobody
  /// knows whether the whole answer stands there already, and it is not sent
  /// again: the next process must not remove it.
  String? takePreview(OutgoingMessage message) {
    final entry = _find(message);
    final preview = entry?.shown.preview;
    if (preview != null) _previews.remove(entry!.target, preview);
    return preview;
  }

  ({DeliveryTarget target, String answer, ShownText shown})? _find(
    OutgoingMessage message,
  ) => _expected
      .where(
        (entry) =>
            entry.answer == message.text &&
            entry.target.channel == message.target.channel &&
            entry.target.chatId == message.target.chatId &&
            entry.target.threadId == message.target.threadId,
      )
      .firstOrNull;

  /// Tells what became of [message]. The ledger tries a deferred one again, and
  /// it may then still use the preview.
  void sent(OutgoingMessage message, SendOutcome outcome) {
    final entry = _find(message);
    if (entry == null) return;
    if (outcome is! SendDeferred) {
      _expected.remove(entry);
    } else if (entry.shown.preview case final preview?) {
      _previews.add(entry.target, preview);
    }
  }

  /// Removes what an earlier process left in the chats of [channel], which can
  /// be reached now.
  Future<void> cleanUp(String channel) async {
    for (final (:target, :preview) in _previews.takeLeftovers(channel)) {
      _previews.remove(target, preview);
      try {
        await _outlets.run(
          target,
          (adapter, cancel) =>
              adapter.dropPreview(target, preview, cancel: cancel),
        );
      } on Exception catch (error) {
        _log.info('A preview on $channel stays: ${error.runtimeType}');
      }
    }
  }

  void close() {
    for (final view in _views.values) {
      view.abandon();
    }
    _views.clear();
  }
}
