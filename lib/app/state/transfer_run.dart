import 'dart:async';

import 'package:fc_client/fc_client.dart' show LocalFile, Trouble;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show Provider;

import '../../local/this_phone.dart' show StorageProgress;
import '../parts/attempt.dart';

/// Where making or bringing back a backup stands.
sealed class TransferState {
  const TransferState();
}

final class TransferIdle extends TransferState {
  const TransferIdle();
}

final class TransferRunning extends TransferState {
  const TransferRunning(this.done);

  /// From 0 to 1.
  final double done;
}

final class TransferDone extends TransferState {
  const TransferDone(this.path, {this.hasDamagedChats = false});

  /// Of the file that was written, if one was.
  final String? path;

  /// The backup has everything but chats and routines that can be used.
  final bool hasDamagedChats;
}

final class TransferFailed extends TransferState {
  const TransferFailed(this.trouble);

  final Trouble trouble;
}

/// Whatever copies all data of this phone. It outlives the page, so that
/// whoever comes back sees how far it is, or what came of it.
final transfersProvider = Provider<Transfers>((ref) {
  final transfers = Transfers();
  ref.onDispose(transfers.dispose);
  return transfers;
});

final class Transfers {
  final TransferRun backup = TransferRun();
  final TransferRun restore = TransferRun();

  /// Another try with the data of version 1.
  final TransferRun oldVersion = TransferRun();

  /// The user is choosing the file to restore. On some phones the page takes
  /// taps until the files appear.
  bool isChoosing = false;

  /// What [restore] is about.
  LocalFile? restored;

  /// Whether [restored] opens only with a password.
  bool restoredIsLocked = false;

  void dispose() {
    backup.dispose();
    restore.dispose();
    oldVersion.dispose();
  }
}

/// Follows one backup or restore. It goes on when the sheet that started it is
/// closed, and even when the page is gone: stopping halfway would leave a broken
/// file or half a phone.
final class TransferRun extends ValueNotifier<TransferState> {
  TransferRun() : super(const TransferIdle());

  bool _isGone = false;

  bool get isRunning => value is TransferRunning;

  /// Completes when nothing runs any more.
  Future<void> get ended async {
    if (!isRunning) return;
    final end = Completer<void>();
    void look() {
      if (!isRunning && !end.isCompleted) end.complete();
    }

    addListener(look);
    await end.future;
    if (!_isGone) removeListener(look);
  }

  /// Does nothing while another one runs.
  Future<void> start(Stream<StorageProgress> Function() begin) async {
    if (isRunning) return;
    _set(const TransferRunning(0));
    String? path;
    var hasDamagedChats = false;
    try {
      await for (final step in begin()) {
        path = step.path ?? path;
        hasDamagedChats |= step.hasDamagedChats;
        _set(TransferRunning(step.done));
      }
      _set(TransferDone(path, hasDamagedChats: hasDamagedChats));
    } on Exception catch (error, trace) {
      _set(TransferFailed(troubleOf(error, trace)));
    }
  }

  /// Forgets a result that has been seen.
  void reset() {
    if (!isRunning) _set(const TransferIdle());
  }

  void _set(TransferState next) {
    if (!_isGone) value = next;
  }

  @override
  void dispose() {
    _isGone = true;
    super.dispose();
  }
}
