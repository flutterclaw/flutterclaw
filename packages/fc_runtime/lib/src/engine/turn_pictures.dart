import 'package:fc_llm/fc_llm.dart';
import 'package:logging/logging.dart';

import '../api/refusal.dart';
import '../attachments/file_notes.dart';
import '../attachments/picture_copies.dart';
import '../store/message_store.dart';
import 'history.dart';
import 'refused_turns.dart';
import 'turn.dart';

final Logger _log = Logger('fc.engine');

typedef _Sent = ({HistoryRow row, int index, MediaPart file});

/// Keeps the pictures of a chat small enough for its provider.
///
/// New ones get their copy before the first request that has them, so that what
/// was sent never changes. Only a refusal is a reason to change what is older.
final class TurnPictures {
  TurnPictures(this._turn) : _copies = PictureCopies(_turn.kernel);

  final Turn _turn;
  final PictureCopies _copies;
  bool _hasLeftOutLargest = false;

  ModelInfo get _model => _turn.kernel.models.info(_turn.models.first);

  /// Makes the copies of the pictures that no answer came after: those the user
  /// has sent, and those that tools have returned. What a stopped turn did not
  /// get to is among them in the next one.
  Future<void> copyNew() async {
    final model = _model;
    final history = _turn.kernel.store.messages.history(_turn.sessionId);
    final rows = [
      for (final row in history.skip(lastAnswerIn(history) + 1))
        if (row.sendsMedia &&
            row.message.media.any((file) => _copies.needs(file, model)))
          row,
    ];
    if (rows.isEmpty) return;
    _tellThatItTakesTime();
    for (final HistoryRow(:message) in rows) {
      _turn.kernel.store.messages.setMedia(message.id, [
        for (final file in message.media)
          await _copies.prepare(file, model, cancel: _turn.cancel),
      ]);
    }
    _turn.feed.clearWaiting();
  }

  /// Makes copies of the pictures that are still sent as they are, which older
  /// chats have. Returns whether there were any. With [isAboutOne] the provider
  /// has complained about one picture, maybe about its sides, so a copy is
  /// worth it that has no fewer bytes.
  Future<bool> copyOriginals({bool isAboutOne = false}) => _replace(
    _sent.where((sent) => sent.file.modelCopy == null),
    maxSide: PictureCopies.usualSide,
    evenIfNotSmaller: isAboutOne,
  );

  /// Makes smaller copies of all pictures. Returns whether that saves anything.
  Future<bool> copySmaller() =>
      _replace(_sent, maxSide: PictureCopies.smallSide);

  Future<bool> _replace(
    Iterable<_Sent> pictures, {
    required int maxSide,
    bool evenIfNotSmaller = false,
  }) async {
    final chosen = pictures.toList();
    if (chosen.isEmpty) return false;
    _tellThatItTakesTime();
    var hasAny = false;
    for (final (:row, :index, :file) in chosen) {
      final copy = await _make(file, maxSide);
      if (copy == null) continue;
      if (copy.bytes >= file.forModel.blob.bytes && !evenIfNotSmaller) continue;
      _set(row, index, (file) => file.withModelCopy(copy));
      hasAny = true;
    }
    _turn.feed.clearWaiting();
    return hasAny;
  }

  /// Without room for it there is no copy, and the picture is left out instead.
  Future<BlobRef?> _make(MediaPart file, int maxSide) async {
    try {
      return await _copies.make(file, maxSide: maxSide, cancel: _turn.cancel);
    } on RuntimeRefusal {
      return null;
    }
  }

  /// Leaves out pictures that cannot be made smaller, for good: the older half
  /// of all, or with [isAboutOne] the largest, which must be the reason.
  /// Returns whether there were any, so it ends by itself when it is asked again
  /// and again.
  bool leaveOut({bool isAboutOne = false}) {
    final sent = _sent;
    if (sent.isEmpty) return false;
    if (isAboutOne) {
      sent.sort(
        (a, b) => b.file.forModel.blob.bytes - a.file.forModel.blob.bytes,
      );
    }
    final count = isAboutOne && !_hasLeftOutLargest
        ? 1
        : (sent.length + 1) ~/ 2;
    _hasLeftOutLargest |= isAboutOne;
    // A single one is too large by itself. Looked at again, it would be refused
    // again.
    final isTooLarge = isAboutOne || sent.length == 1;
    for (final (:row, :index, file: _) in sent.take(count)) {
      _set(
        row,
        index,
        (file) => file.withRefusal(tooLargeNote(file, byItself: isTooLarge)),
      );
    }
    _log.info('Pictures were too large for the provider: $count left out');
    return true;
  }

  /// Reads the row again, because another of its pictures may have changed.
  void _set(HistoryRow row, int index, MediaPart Function(MediaPart) change) {
    final messages = _turn.kernel.store.messages;
    final now = messages
        .history(_turn.sessionId)
        .where((other) => other.message.id == row.message.id)
        .firstOrNull;
    if (now == null) return;
    final files = [...now.message.media];
    files[index] = change(files[index]);
    messages.setMedia(row.message.id, files);
  }

  /// The pictures of the next request, oldest first.
  List<_Sent> get _sent {
    final model = _model;
    final history = _turn.kernel.store.messages.history(_turn.sessionId);
    return [
      for (final row in withoutLeftOut(history))
        if (row.sendsMedia)
          for (final (index, file) in row.message.media.indexed)
            if (file.isImage && isSentTo(model, file))
              (row: row, index: index, file: file),
    ];
  }

  void _tellThatItTakesTime() => _turn.feed.status(
    'files',
    _turn.kernel.say('Reading the attached files'),
  );
}
