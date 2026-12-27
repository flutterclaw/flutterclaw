import 'dart:async';

import 'package:fc_client/fc_client.dart' show LocalFile, Trouble;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show Provider;

import '../../app/parts/attempt.dart';
import '../../local/this_phone.dart' show StorageProgress;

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
  const TransferDone(this.path);

  /// Of the file that was written, if one was.
  final String? path;
}

final class TransferFailed extends TransferState {
  const TransferFailed(this.trouble);

  final Trouble trouble;
}

/// The backup and the restore of this phone. They outlive the page, so that
/// whoever comes back sees how far they are, or what came of them.
final transfersProvider = Provider<Transfers>((ref) {
  final transfers = Transfers();
  ref.onDispose(transfers.dispose);
  return transfers;
});

final class Transfers {
  final TransferRun backup = TransferRun();
  final TransferRun restore = TransferRun();

  /// What [restore] is about.
  LocalFile? restored;

  void dispose() {
    backup.dispose();
    restore.dispose();
  }
}

/// Follows one backup or restore. It goes on when the sheet that started it is
/// closed, and even when the page is gone: stopping halfway would leave a broken
/// file or half a phone.
final class TransferRun extends ValueNotifier<TransferState> {
  TransferRun() : super(const TransferIdle());

  bool _isGone = false;

  bool get isRunning => value is TransferRunning;

  /// Does nothing while another one runs.
  Future<void> start(Stream<StorageProgress> Function() begin) async {
    if (isRunning) return;
    _set(const TransferRunning(0));
    String? path;
    try {
      await for (final step in begin()) {
        path = step.path ?? path;
        _set(TransferRunning(step.done));
      }
      _set(TransferDone(path));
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
