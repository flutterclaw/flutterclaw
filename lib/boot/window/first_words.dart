import 'dart:async';
import 'dart:io';

import 'package:fc_client/fc_client.dart' show LocalFile, Trouble;
import 'package:fc_design/fc_design.dart' show showFcConfirm;
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../../local/this_phone.dart' show PhoneReady;
import '../core/app_core.dart';
import '../errors/start_guard.dart';

final Logger _log = Logger('app.start');

/// Tells the user what happened to the app itself, once each, when there is a
/// window to say it in.
final class FirstWords {
  FirstWords(this._core, this._guard, {required this._home});

  /// Which damaged files the user knows about, a name in every line.
  static const String knownSetting = 'boot.damaged';

  final AppCore _core;
  final StartGuard _guard;

  /// The directory of the agents of this phone.
  final String _home;
  bool _hasPaused = false;
  StreamSubscription<Object?>? _waiting;

  /// Call it when the first page is on the screen.
  void say() {
    if (_guard.isPaused && !_hasPaused) {
      _hasPaused = true;
      unawaited(_offerStart());
    }
    if (_core.phone.state.value is PhoneReady) {
      unawaited(_tellOfDamage());
    } else {
      _waiting ??= _core.phone.state.changes.listen((state) {
        if (state is PhoneReady) unawaited(_tellOfDamage());
      });
    }
  }

  Future<void> _offerStart() async {
    final context = _core.navigator.state?.context;
    if (context == null) return;
    final words = _core.host.words;
    final starts = await showFcConfirm(
      context,
      title: words.bootPausedTitle,
      message: words.bootPausedText,
      confirm: words.bootPausedStart,
      cancel: words.bootPausedLater,
    );
    if (starts) await _core.phone.restart();
  }

  /// A database that could not be read was set aside when the agents started,
  /// and they have begun a new one.
  Future<void> _tellOfDamage() async {
    final context = _core.navigator.state?.context;
    if (context == null) return;
    final damaged = _newlyDamaged();
    if (damaged == null) return;
    final words = _core.host.words;
    final wantsToShare = await showFcConfirm(
      context,
      title: words.bootDamagedTitle,
      message: words.bootDamagedText,
      confirm: words.bootDamagedShare,
      cancel: words.bootDamagedClose,
    );
    if (!wantsToShare) return;
    try {
      await _core.parts.outside.share(
        files: [
          LocalFile(
            id: damaged.path,
            name: p.basename(damaged.path),
            mimeType: 'application/octet-stream',
            path: damaged.path,
            size: damaged.lengthSync(),
            read: (path) => File(path).openRead(),
          ),
        ],
      );
    } on Trouble catch (trouble) {
      _log.warning('The damaged file was not shared: ${trouble.kind.name}');
    }
  }

  /// The latest one the user has not heard of. From here on they have.
  File? _newlyDamaged() {
    final home = Directory(_home);
    if (!home.existsSync()) return null;
    final setting = _core.preferences.text(knownSetting);
    final known = {...?setting.value?.split('\n')};
    final all = [
      for (final entry in home.listSync())
        if (entry is File && _isDamaged(p.basename(entry.path))) entry,
    ]..sort((a, b) => a.path.compareTo(b.path));
    final news = [
      for (final file in all)
        if (!known.contains(p.basename(file.path))) file,
    ];
    if (news.isEmpty) return null;
    setting.value = [for (final file in all) p.basename(file.path)].join('\n');
    return news.last;
  }

  /// Not the files that belong to it, which end in `-wal` and `-shm`.
  static bool _isDamaged(String name) =>
      RegExp(r'^state\.db\.damaged-\d+$').hasMatch(name);

  Future<void> close() async => _waiting?.cancel();
}
