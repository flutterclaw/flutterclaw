import 'dart:async';
import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';
import 'package:sqlite3/sqlite3.dart';

import '../api/trouble.dart';
import '../ports/outbox.dart';
import 'chat_queue.dart';
import 'outbox_files.dart';
import 'outbox_store.dart';
import 'parcel.dart';

final Logger _log = Logger('fc.client.outbox');

/// What to do after a [Trouble].
enum _Next {
  /// Try again after a while, unless the connection breaks before.
  later,

  /// Wait until the connection comes up again.
  whenBack,

  /// Let the user decide.
  never,
}

/// Brings messages to one machine for as long as one connection lasts.
///
/// Every step is written down before the next one begins, and everything can be
/// repeated with the same ids, so it does not matter where it is interrupted.
final class Courier {
  Courier(
    this._sender, {
    required this._store,
    required this._files,
    required this._clock,
    required this._backoff,
    required this._onBorn,
    required this._onChange,
  });

  /// Older messages may not fit any more, so the user is asked.
  static const Duration maxAge = Duration(hours: 24);

  final ChatSender _sender;
  final OutboxStore _store;
  final OutboxFiles _files;
  final Clock _clock;
  final RetryBackoff _backoff;
  final void Function(ChatQueue queue) _onBorn;

  /// The first message of a queue left it, or began to wait for the user.
  final void Function(ChatQueue queue) _onChange;

  /// Cancelled when the connection is gone.
  final CancelToken _line = CancelToken();

  void close() => _line.cancel('No connection');

  static bool isTooOld(Parcel parcel, DateTime now) =>
      now.difference(parcel.wantedAt) > maxAge;

  static const Trouble tooOld = Trouble(
    TroubleKind.changed,
    detail: 'The message waited for more than a day',
  );

  /// Works on [queue] until it is empty, the user has to decide something, or
  /// the connection is gone.
  Future<void> serve(ChatQueue queue) async {
    if (queue.isServed || _line.isCancelled) return;
    queue.isServed = true;
    var failures = 0;
    while (!_line.isCancelled) {
      final parcel = queue.head;
      if (parcel == null || parcel.trouble != null) break;
      if (isTooOld(parcel, _clock.now())) {
        refuse(queue, parcel, tooOld);
        break;
      }
      final work = parcel.work = _line.child();
      queue.publish();
      try {
        await _deliver(queue, parcel, work);
        failures = 0;
      } on Object catch (error, stack) {
        if (_line.isCancelled) break;
        // It was taken back.
        if (!queue.parcels.contains(parcel)) continue;
        final trouble = _troubleOf(error, stack);
        final next = _nextAfter(trouble.kind);
        if (next == _Next.never) {
          refuse(queue, parcel, trouble);
          break;
        }
        _log.info('A message waits: ${trouble.kind.name}');
        if (next == _Next.whenBack) break;
        await _pause(queue, trouble, ++failures);
      } finally {
        work.dispose();
        // Over a new connection somebody else may work on it already.
        if (identical(parcel.work, work)) {
          parcel
            ..work = null
            ..progress = null;
        }
      }
    }
    // After the end of the connection somebody else may serve it already.
    if (_line.isCancelled) return;
    queue
      ..isServed = false
      ..publish();
  }

  Future<void> _pause(ChatQueue queue, Trouble trouble, int failures) async {
    final wait = _backoff.delayFor(failures);
    final wish = trouble.retryAfter ?? Duration.zero;
    final pause = queue.pause = _line.child();
    queue.publish();
    try {
      await pause.delay(
        Duration(microseconds: max(wait.inMicroseconds, wish.inMicroseconds)),
      );
    } on CancelledException {
      // The user does not want to wait, or the connection is gone.
    } finally {
      pause.dispose();
      if (!_line.isCancelled) queue.pause = null;
    }
  }

  Future<void> _deliver(
    ChatQueue queue,
    Parcel parcel,
    CancelToken work,
  ) async {
    await work.race(
      _files.keep(parcel, (position) => _store.saveFile(parcel, position)),
    );
    await _create(queue, work);
    await _upload(queue, parcel, work);
    work.throwIfCancelled();
    final hadLeft = parcel.mayHaveLeft;
    if (!hadLeft) {
      _store.saveLeaving(parcel);
      parcel.mayHaveLeft = true;
    }
    try {
      await work.race(
        _sender.submit(
          queue.ref,
          id: parcel.id,
          text: parcel.text,
          files: [for (final file in parcel.files) file.receipt!],
          mode: parcel.mode,
          isShared: parcel.isShared,
          agreedTo: parcel.agreedTo,
          cancel: work,
        ),
      );
    } on Trouble catch (trouble) {
      _learnFrom(trouble, parcel, hadLeft: hadLeft);
      rethrow;
    }
    _arrived(queue, parcel);
  }

  /// A refusal is an answer: the machine does not have the message, and what
  /// was uploaded for it may be gone. When something broke there, nobody knows,
  /// and a refusal says nothing about an earlier attempt that [hadLeft].
  static void _learnFrom(
    Trouble trouble,
    Parcel parcel, {
    required bool hadLeft,
  }) {
    if (_nextAfter(trouble.kind) != _Next.never) return;
    if (trouble.kind == TroubleKind.broken) return;
    parcel.mayHaveLeft = hadLeft;
    for (final file in parcel.files) {
      file.receipt = null;
    }
  }

  Future<void> _create(ChatQueue queue, CancelToken work) async {
    final birth = queue.birth;
    if (birth == null || birth.chatId != null) return;
    final chatId = await work.race(
      _sender.createChat(
        agentId: birth.temporary.agentId,
        requestId: birth.requestId,
        cancel: work,
      ),
    );
    _store.saveBirth(birth, chatId);
    birth.chatId = chatId;
    queue.refLive.value = birth.ref;
    _onBorn(queue);
    queue.publish();
  }

  Future<void> _upload(ChatQueue queue, Parcel parcel, CancelToken work) async {
    final files = [
      for (final file in parcel.files)
        file.receipt == null ? await _files.open(file) : null,
    ];
    final total = files.fold(0, (sum, file) => sum + (file?.size ?? 0));
    var done = 0;
    for (final (position, file) in files.indexed) {
      if (file == null) continue;
      final receipt = await work.race(
        _sender.upload(
          queue.ref,
          file,
          onProgress: (part) {
            if (work.isCancelled || total == 0) return;
            final progress = (done + part.clamp(0, 1) * file.size!) / total;
            // Steps smaller than this cannot be seen.
            if (progress - (parcel.progress ?? 0) < 0.02 && progress < 1) {
              return;
            }
            parcel.progress = progress;
            queue.publish();
          },
          cancel: work,
        ),
      );
      parcel.files[position].receipt = receipt;
      _store.saveFile(parcel, position);
      done += file.size!;
    }
  }

  void _arrived(ChatQueue queue, Parcel parcel) {
    queue.parcels.remove(parcel);
    if (parcel.isGone) return queue.publish();
    parcel.isGone = true;
    final isFirst = queue.isUnborn;
    queue.birth?.hasArrived = true;
    try {
      _store.remove([parcel], arrivedIn: isFirst ? queue.birth : null);
    } on SqliteException catch (error) {
      // It will be sent again after a restart, with the same id and therefore
      // without an effect.
      _log.warning('Cannot tick off a message (${error.extendedResultCode})');
    }
    queue.publish();
    _onChange(queue);
    unawaited(_files.discard([parcel]));
  }

  /// Stops trying to send [parcel] until the user wants it again.
  void refuse(ChatQueue queue, Parcel parcel, Trouble trouble) {
    if (parcel.isGone) return;
    _log.info('A message is not sent: ${trouble.kind.name}');
    writeRefusal(_store, parcel, trouble);
    queue.publish();
    _onChange(queue);
  }

  static void writeRefusal(OutboxStore store, Parcel parcel, Trouble trouble) {
    parcel.trouble = trouble;
    if (!parcel.isSaved) return;
    try {
      store.saveState(parcel);
    } on SqliteException catch (error) {
      _log.warning('Cannot write a refusal (${error.extendedResultCode})');
    }
  }

  static Trouble _troubleOf(Object error, StackTrace stack) {
    switch (error) {
      case Trouble():
        return error;
      case TimeoutException() || CancelledException():
        return const Trouble(TroubleKind.timeout);
      case SqliteException(:final extendedResultCode):
        // Such as a full disk. Nothing is sent that is not written down.
        _log.warning('Cannot write to the outbox ($extendedResultCode)');
        return const Trouble(TroubleKind.busy);
      default:
        _log.severe('Sending failed: ${error.runtimeType}', null, stack);
        return Trouble(TroubleKind.broken, detail: '${error.runtimeType}');
    }
  }

  /// A failure of the connection can be known here before the machine knows
  /// that it is gone, and a request can run out of time on a good connection:
  /// trying again covers both.
  static _Next _nextAfter(TroubleKind kind) => switch (kind) {
    TroubleKind.busy ||
    TroubleKind.notReady ||
    TroubleKind.offline ||
    TroubleKind.unreachable ||
    TroubleKind.unknownHost ||
    TroubleKind.refused ||
    TroubleKind.timeout => _Next.later,
    TroubleKind.signInNeeded ||
    TroubleKind.signedOut ||
    TroubleKind.waitingForApproval => _Next.whenBack,
    _ => _Next.never,
  };
}
