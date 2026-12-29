import 'dart:async';

import 'package:fc_client/fc_client.dart' show LiveValue, Trouble, TroubleKind;
import 'package:fc_native/fc_native.dart'
    show
        NativeErrorCode,
        NativeException,
        SandboxChanged,
        SandboxEvent,
        SandboxInstallProgress,
        SandboxPhase,
        SandboxStatus;
import 'package:fc_runtime/fc_runtime.dart' show WorkLease;
import 'package:logging/logging.dart';

import '../../app/services/linux_home.dart';
import '../host_failure.dart';
import 'sandbox_watch.dart';

final Logger _log = Logger('host.linux');

/// [LinuxHome] of iOS, and of a phone whose processor has no system to install.
final class NoLinux implements LinuxHome {
  @override
  final LiveValue<LinuxState> state = LiveValue(const LinuxUnsupported());

  @override
  Future<void> install() =>
      Future.error(const Trouble(TroubleKind.unsupported));

  @override
  void cancelInstall() {}

  @override
  Future<void> remove() async {}
}

/// Installs and removes the Linux system.
final class PhoneLinux implements LinuxHome {
  PhoneLinux(this._watch, {required this._hold, required this._isOnline}) {
    _news = _watch.news.listen(_take);
    if (_watch.status case final status?) state.value = _stateOf(status);
  }

  /// How much of the time each step takes, about. Unknown steps of a newer
  /// native side do not move the bar.
  static const Map<String, (double, double)> _steps = {
    'download': (0, 0.55),
    'verify': (0.55, 0.58),
    'unpack': (0.58, 0.75),
    'packages': (0.75, 0.97),
    'check': (0.97, 0.99),
  };

  final SandboxWatch _watch;

  /// Keeps the phone awake for a transfer.
  final Future<WorkLease> Function() _hold;
  final bool Function() _isOnline;
  late final StreamSubscription<SandboxEvent> _news;
  Future<void>? _installing;

  /// Until the phone has answered for the first time, it looks as if nothing
  /// was installed.
  @override
  final LiveValue<LinuxState> state = LiveValue(
    const LinuxMissing(downloadBytes: 0),
  );

  /// A second call waits for the first one. Completes normally when it was
  /// cancelled; [state] says how it ended.
  @override
  Future<void> install() =>
      _installing ??= _install().whenComplete(() => _installing = null);

  Future<void> _install() async {
    state.value = const LinuxInstalling(0);
    final lease = await _tryToHold();
    try {
      await _watch.sandbox.install();
    } on NativeException catch (error, stack) {
      if (error.code == NativeErrorCode.cancelled) return;
      _log.warning('Linux was not installed: $error');
      Error.throwWithStackTrace(_troubleOf(error), stack);
    } finally {
      await _watch.refresh();
      await lease?.release();
    }
  }

  /// The installation is worth trying without it: the user is looking.
  Future<WorkLease?> _tryToHold() async {
    try {
      return await _hold();
    } on HostFailure catch (error) {
      _log.info('Installing without a lease: $error');
      return null;
    }
  }

  @override
  void cancelInstall() => unawaited(
    _watch.sandbox.cancelInstall().onError<NativeException>(
      (error, _) => _log.warning('The installation goes on: $error'),
    ),
  );

  @override
  Future<void> remove() async {
    try {
      await _watch.sandbox.remove();
    } on NativeException catch (error, stack) {
      _log.warning('Linux was not removed: $error');
      Error.throwWithStackTrace(_troubleOf(error), stack);
    } finally {
      await _watch.refresh();
    }
  }

  void _take(SandboxEvent event) {
    switch (event) {
      case SandboxChanged(:final status):
        // The first percents may be there before this.
        if (status.phase == SandboxPhase.installing &&
            state.value is LinuxInstalling) {
          return;
        }
        state.value = _stateOf(status);
      case SandboxInstallProgress(:final stage, :final done, :final total):
        final (from, to) = _steps[stage] ?? (null, null);
        if (from == null || to == null) return;
        final part = total > 0 ? (done / total).clamp(0, 1) : 0;
        final next = from + (to - from) * part;
        // Never back, except when it starts again.
        if (state.value case LinuxInstalling(:final done)
            when done > next && stage != 'download') {
          return;
        }
        state.value = LinuxInstalling(next);
      default:
    }
  }

  static LinuxState _stateOf(SandboxStatus status) => switch (status.phase) {
    SandboxPhase.unsupported => const LinuxUnsupported(),
    SandboxPhase.missing => LinuxMissing(downloadBytes: status.downloadBytes),
    SandboxPhase.installing => const LinuxInstalling(0),
    SandboxPhase.ready || SandboxPhase.outdated => LinuxReady(
      version: _nameOf(status.version),
      bytes: status.bytesOnDisk > 0 ? status.bytesOnDisk : null,
    ),
    SandboxPhase.broken => const LinuxBroken(
      'Files of the system are missing or damaged.',
    ),
  };

  /// `3.25.1-r1` is a detail of ours; people know "Alpine 3.25".
  static String _nameOf(String? version) {
    final short = RegExp(r'^\d+\.\d+').stringMatch(version ?? '');
    return short == null ? 'Alpine' : 'Alpine $short';
  }

  Trouble _troubleOf(NativeException error) => Trouble(switch (error.code) {
    NativeErrorCode.unsupported => TroubleKind.unsupported,
    NativeErrorCode.noSpace => TroubleKind.storageFull,
    _ when !_isOnline() => TroubleKind.offline,
    _ => TroubleKind.broken,
  }, detail: error.message);

  Future<void> close() async {
    await _news.cancel();
    state.close();
  }
}
