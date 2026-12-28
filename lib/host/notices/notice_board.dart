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
  final Map<String, ({String content, String? thread})> _shown = {};
  Future<void> _last = Future.value();

  /// Shows [notice], or changes the one with the same id. One that says the same
  /// as before is not shown again, also when the user has swiped it away.
  void show(NoticeSpec notice) {
    final content = _contentOf(notice);
    if (_shown[notice.id]?.content == content) return;
    _shown[notice.id] = (content: content, thread: notice.threadId);
    _send(() async {
      try {
        await _native.show(notice);
      } on NativeException catch (error) {
        // Shown when there is another chance.
        if (_shown[notice.id]?.content == content) _shown.remove(notice.id);
        if (error.code != NativeErrorCode.permission) rethrow;
        _log.info('Notifications are off');
      }
    });
  }

  void dismiss(String id) {
    _shown.remove(id);
    _send(() => _native.dismiss(id));
  }

  /// Removes everything about one thread, also what an earlier process has left.
  void dismissThread(String thread) {
    _shown.removeWhere((_, notice) => notice.thread == thread);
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
