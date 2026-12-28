import 'dart:async';

import 'package:fc_native/fc_native.dart'
    show NativeErrorCode, NativeException, NativeNotices, NoticeSpec;
import 'package:logging/logging.dart';

final Logger _log = Logger('host.notices');

/// The notifications of this process, each under a name of its own. All of them
/// go through here, one call after the other, so that removing one can never
/// overtake showing it.
final class NoticeBoard {
  NoticeBoard(this._native);

  final NativeNotices _native;
  final Map<String, NoticeSpec> _shown = {};
  Future<void> _last = Future.value();

  /// Shows [notice], or changes the one with the same id. One that says the same
  /// as before is not shown again, also when the user has swiped it away.
  void show(NoticeSpec notice) {
    if (_shown[notice.id] case final before?
        when _contentOf(before) == _contentOf(notice)) {
      return;
    }
    _shown[notice.id] = notice;
    _send(() async {
      try {
        await _native.show(notice);
      } on NativeException catch (error) {
        // Shown when there is another chance.
        if (identical(_shown[notice.id], notice)) _shown.remove(notice.id);
        if (error.code != NativeErrorCode.permission) rethrow;
        _log.info('Notifications are off');
      }
    });
  }

  /// Shows those again that [renewed] changes. The phone does not say which ones
  /// were swiped away, so one of them can come back.
  void renew(NoticeSpec Function(NoticeSpec notice) renewed) =>
      _shown.values.map(renewed).toList().forEach(show);

  void dismiss(String id) {
    _shown.remove(id);
    _send(() => _native.dismiss(id));
  }

  /// Removes everything about one thread, also what an earlier process has left.
  void dismissThread(String thread) {
    _shown.removeWhere((_, notice) => notice.threadId == thread);
    _send(() => _native.dismissThread(thread));
  }

  /// Removes everything this process has shown.
  void clear() => _shown.keys.toList().forEach(dismiss);

  /// The user used it, and the system has removed it.
  void forget(String id) => _shown.remove(id);

  void setBadge(int count) => _send(() => _native.setBadge(count));

  /// Completes when the phone has heard everything that was said until now.
  Future<void> get settled => _last;

  void _send(Future<void> Function() call) => _last = _last.then((_) async {
    try {
      await call();
    } on NativeException catch (error) {
      _log.warning('A notification did not change: $error');
    }
  });

  static String _contentOf(NoticeSpec notice) => [
    notice.topic.name,
    notice.title,
    notice.body,
    notice.hiddenText,
    notice.payload,
    for (final button in notice.buttons) ...[
      button.id,
      button.label,
      if (button.opensApp) 'app',
    ],
  ].join('\u0000');
}
