import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

import '../adapter/channel_adapter.dart';
import '../adapter/channel_event.dart';
import 'chat_origin.dart';
import 'outlets.dart';
import 'preview_log.dart';

final Logger _log = Logger('fc.channels.presenter');

/// The text of the agent between two rounds of tools, and the message that
/// shows it.
final class ShownText {
  ShownText(this.segment);

  final int segment;
  String text = '';

  /// What the chat shows by now.
  String shown = '';

  /// Identifies the preview. Null until there is one.
  String? preview;

  /// Whether a tool call follows, so that nothing is added any more.
  bool isSealed = false;

  /// Whether it stays in the chat as a message of its own.
  bool isKept = false;

  /// Whether it has waited for its first interval. Until then the preview would
  /// hold two words, and so would the notification about it.
  bool isRipe = false;

  bool get isShown => preview != null;
}

/// Shows in a chat what one turn is doing: "typing…" until there is text, then
/// the text while it is written.
///
/// A message as a preview waits for one interval, so a short answer is simply
/// sent. A draft begins at once.
/// Showing progress is a courtesy: the first failure ends it for this turn, and
/// the answer arrives all the same.
final class TurnView {
  TurnView({
    required this.origin,
    required this._outlets,
    required this._previews,
    required this._clock,
    this.longestTyping = const Duration(minutes: 2),
  }) : _traits = _outlets.traitsOf(origin.channel),
       _startedAt = _clock.elapsed();

  final ChatOrigin origin;
  final Outlets _outlets;
  final PreviewLog _previews;
  final Clock _clock;

  /// Typing costs a request every few seconds, and after a while nobody is
  /// looking any more.
  final Duration longestTyping;
  final ChannelTraits _traits;
  final CancelToken _cancel = CancelToken();

  ShownText _now = ShownText(0);

  /// Earlier rounds whose previews stay until the next one takes their place.
  final List<ShownText> _old = [];

  /// A draft is one place that shows whatever is being written.
  String? _draft;
  Timer? _typing;
  Timer? _rest;
  final Duration _startedAt;
  bool _isWaiting = false;
  bool _isSending = false;
  bool _isOver = false;
  bool _hasFailed = false;

  /// Whether a preview is a message that can become the lasting one.
  bool get hasMessagePreviews => _support == PreviewSupport.message;

  /// Removes the preview of a round that leaves nothing behind.
  void drop(ShownText shown) {
    if (hasMessagePreviews) unawaited(_drop(shown));
  }

  PreviewSupport get _support => origin.kind == ChatKind.group
      ? _traits.groupPreview
      : _traits.directPreview;

  void start() => _type();

  void addText(TextStreamed event) {
    if (_isOver) return;
    if (event.segment != _now.segment) {
      if (_support == PreviewSupport.message && (_now.isShown || _isSending)) {
        _old.add(_now);
      }
      _now = ShownText(event.segment);
    }
    final known = _now.text;
    if (event.offset > known.length) return; // Joined in the middle.
    _now.text = known.substring(0, event.offset) + event.text;
    _show();
  }

  /// Takes over a turn that was running before anybody listened.
  void join(LiveTurn live) {
    _now = ShownText(live.segment)..text = live.text;
    if (live.text.isNotEmpty) _show();
  }

  /// Ends the round: what was said in it becomes a message that stays. Returns
  /// the text whose preview becomes the beginning of that message, or null when
  /// [event] is about another round than the one shown.
  ShownText? keep(SegmentSealed event) {
    if (_isOver || event.segment != _now.segment) return null;
    final kept = _now
      ..isSealed = true
      ..isKept = true
      ..text = event.text;
    _rest?.cancel();
    _rest = null;
    // What comes next is a new draft, as this one becomes a message.
    _draft = null;
    _now = ShownText(-1);
    _type();
    return kept;
  }

  /// The agent waits for a person, so it is not typing.
  void pause() {
    _isWaiting = true;
    _typing?.cancel();
    _typing = null;
  }

  void resume() {
    _isWaiting = false;
    _type();
  }

  /// Ends the view. When the turn has an answer that will be sent, returns the
  /// text whose preview becomes its beginning; every other preview is removed.
  ShownText? end({required bool hasAnswer}) {
    _isOver = true;
    _typing?.cancel();
    _rest?.cancel();
    // A preview may be on its way, so its id is only looked at when it is the
    // turn of the request that removes it.
    for (final old in _old) {
      unawaited(_drop(old));
    }
    if (hasAnswer) return _support == PreviewSupport.message ? _now : null;
    if (_now.isShown || _isSending) unawaited(_drop(_now));
    return null;
  }

  /// Stops without touching the chat, because the channel is being closed.
  void abandon() {
    _isOver = true;
    _typing?.cancel();
    _rest?.cancel();
    _cancel.cancel('closing');
  }

  void _show() {
    if (_support == PreviewSupport.none ||
        _hasFailed ||
        _isOver ||
        _isSending ||
        _rest != null ||
        !_isWorthShowing(_now)) {
      return;
    }
    // A draft costs nothing and notifies nobody, so it begins with the first
    // words.
    final isBeginning =
        _support == PreviewSupport.draft &&
        !_now.isShown &&
        _now.text.trim().length >= _firstDraft;
    if (_now.isRipe || _now.isSealed || isBeginning) {
      unawaited(_update(_now));
    } else {
      _pauseBetween();
    }
  }

  /// Fewer characters than these say nothing yet.
  static const int _firstDraft = 4;

  static bool _isWorthShowing(ShownText now) =>
      now.text.trim().isNotEmpty &&
      now.text != now.shown &&
      !_silence.startsWith(now.text.trim());

  /// What an agent writes that has nothing to say. The runtime does not send it.
  static const String _silence = '[SILENT]';

  void _pauseBetween() {
    _rest = Timer(_traits.previewInterval, () {
      _rest = null;
      _now.isRipe = true;
      _show();
    });
  }

  Future<void> _update(ShownText shown) async {
    _isSending = true;
    _typing?.cancel();
    _typing = null;
    try {
      while (_old.isNotEmpty) {
        await _drop(_old.removeAt(0));
      }
      await _outlets.run(origin.target, (adapter, cancel) async {
        // The turn may have ended, or the round, while other messages went
        // first.
        if (_isOver || shown.isKept) return;
        final text = shown.text;
        final preview = await adapter.showPreview(
          origin.target,
          text,
          current: shown.preview ?? _draft,
          cancel: cancel,
        );
        shown.shown = text;
        if (preview == null || preview == shown.preview) return;
        shown.preview = preview;
        if (_support == PreviewSupport.message) {
          _previews.add(origin.target, preview);
        } else {
          _draft = preview;
        }
      }, cancel: _cancel);
    } on Exception catch (error) {
      _giveUp('preview', error);
    } finally {
      _isSending = false;
    }
    if (_isOver || _hasFailed) return;
    if (shown.isSealed) _type();
    _pauseBetween();
  }

  Future<void> _drop(ShownText old) async {
    try {
      await _outlets.run(origin.target, (adapter, cancel) async {
        final preview = old.preview;
        if (preview == null) return;
        await adapter.dropPreview(origin.target, preview, cancel: cancel);
        _previews.remove(origin.target, preview);
      });
    } on Exception catch (error) {
      _log.info('A preview on ${origin.channel} stays: ${error.runtimeType}');
    }
  }

  void _type() {
    final interval = _traits.typingInterval;
    final isWriting = _now.isShown && !_now.isSealed;
    if (interval == null ||
        _typing != null ||
        _isOver ||
        _hasFailed ||
        _isWaiting ||
        _isSending ||
        isWriting ||
        _clock.elapsed() - _startedAt >= longestTyping) {
      return;
    }
    _typing = Timer(interval, () {
      _typing = null;
      _type();
    });
    if (_outlets.isBusy(origin.target)) return;
    unawaited(_typeOnce());
  }

  Future<void> _typeOnce() async {
    try {
      await _outlets.run(
        origin.target,
        (adapter, cancel) => adapter.showTyping(origin.target, cancel: cancel),
        cancel: _cancel,
      );
    } on Exception catch (error) {
      _giveUp('typing', error);
    }
  }

  void _giveUp(String what, Exception error) {
    if (_isOver) return;
    _hasFailed = true;
    _typing?.cancel();
    _typing = null;
    _log.info(
      'No more progress of this turn on ${origin.channel}: '
      '$what: ${error.runtimeType}',
    );
  }
}
