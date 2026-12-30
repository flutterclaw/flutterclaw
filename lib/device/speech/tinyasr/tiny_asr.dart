import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:fc_client/fc_client.dart' show LiveValue;
import 'package:fc_core/fc_core.dart';
import 'package:fc_native/fc_native.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../../../app/services/own_recognition.dart';
import '../../../app/state/preferences.dart';
import '../../error_kind.dart';
import 'model_store.dart';
import 'packs.dart';

final _log = Logger('phone.tinyasr');

/// TinyASR on this phone: its files, and the model while somebody needs it.
final class TinyAsr implements OwnRecognition {
  TinyAsr({
    required this._ear,
    required this._store,
    required this._isOn,
    required this._language,
    required Stream<Object?> languageChanges,
    required this._temporary,
    this._packFor = tinyAsrPackFor,
    this._timers = Timer.new,
  }) {
    _subscriptions = [
      for (final changes in [languageChanges, _isOn.changes])
        changes.listen((_) => _show()),
    ];
    _ready = _look();
  }

  final NativeEar _ear;
  final ModelStore _store;
  final Preference<bool> _isOn;

  /// What the user speaks, asked anew every time.
  final String Function() _language;
  final String _temporary;
  final TinyAsrPack? Function(String language) _packFor;
  final Timer Function(Duration, void Function()) _timers;
  late final List<StreamSubscription<Object?>> _subscriptions;

  /// The next sentence of a talk shall not wait for the model.
  static const Duration _rest = Duration(seconds: 45);

  /// Ten seconds of a recording. Whoever gives it up waits no longer than that
  /// takes.
  static const int _piece = 320000;

  final LiveValue<OwnRecognitionState> _state = LiveValue(
    const OwnRecognitionImpossible(),
  );
  late final Future<void> _ready;
  bool _isAble = false;
  DownloadTrouble? _trouble;
  CancelToken? _loading;
  Future<void>? _ended;
  Future<void>? _turningOff;

  /// The model that is in memory, and by how many it is used.
  ({String model, OpenEar ear})? _open;
  final Mutex _opening = Mutex();
  int _users = 0;
  Timer? _closing;
  int _recordings = 0;

  @override
  Live<OwnRecognitionState> get state => _state;

  /// Whether it can listen now for the language of the user.
  bool get isReady => _state.value is OwnRecognitionReady;

  /// The languages it can listen for now, without a download.
  List<String> get languages => isReady ? [_language()] : const [];

  Future<void> _look() async {
    _isAble = await _ear.isThere();
    _show();
  }

  void _show() {
    if (_loading != null) return;
    final pack = _packFor(_language());
    _state.value = switch (pack) {
      _ when !_isAble => const OwnRecognitionImpossible(),
      _ when !_isOn.value => OwnRecognitionOff(pack?.bytes),
      final pack? when _store.has(pack) => const OwnRecognitionReady(),
      _ => OwnRecognitionMissing(pack?.bytes, trouble: _trouble),
    };
  }

  @override
  Future<void> turnOn() async {
    await _ready;
    await _turningOff;
    if (!_isAble || _loading != null) return _ended;
    _trouble = null;
    final pack = _packFor(_language());
    if (pack == null || _store.has(pack)) {
      _isOn.value = true;
      return _show();
    }
    final cancel = _loading = CancelToken();
    _isOn.value = true;
    await (_ended = _load(pack, cancel));
  }

  Future<void> _load(TinyAsrPack pack, CancelToken cancel) async {
    _state.value = const OwnRecognitionLoading(0);
    var shown = 0;
    try {
      await _store.fetch(
        pack,
        cancel: cancel,
        onProgress: (done) {
          final percent = (done * 100).floor();
          if (percent == shown) return;
          shown = percent;
          _state.value = OwnRecognitionLoading(done);
        },
      );
    } on CancelledException {
      // The user has turned it off.
    } on Exception catch (error) {
      _log.warning('The model was not downloaded: ${kindOf(error)}');
      _trouble = error is FileSystemException
          ? DownloadTrouble.noSpace
          : DownloadTrouble.connection;
    } finally {
      _loading = null;
      _show();
    }
  }

  @override
  Future<void> turnOff() =>
      _turningOff ??= _turnOff().whenComplete(() => _turningOff = null);

  Future<void> _turnOff() async {
    await _ready;
    _isOn.value = false;
    _loading?.cancel();
    await _ended;
    _trouble = null;
    _show();
    if (_users == 0) _close();
    try {
      await _store.clear();
    } on FileSystemException catch (error) {
      _log.warning('The model was not deleted: ${kindOf(error)}');
    }
  }

  /// Begins to listen for [language]. Null when it cannot now, and then the
  /// system has to. [HeardSound.finish] or [HeardSound.drop] must follow.
  Future<HeardSound?> listen(String language) =>
      _begin(language, (ear, code) => ear.live(code));

  /// What is said in the recording at [path], empty when nobody speaks. Null when
  /// it cannot do it, or was given up.
  Future<String?> transcribe(
    String path, {
    String? language,
    CancelToken? cancel,
  }) async {
    await _ready;
    if (!isReady) return null;
    final sound = await _begin(
      language ?? _language(),
      (ear, code) => ear.recording(code),
    );
    if (sound == null) return null;
    final plain = File(p.join(_temporary, 'ear_${_recordings++}.pcm'));
    var isOver = false;
    try {
      if (!await _ear.decode(path, to: plain.path)) return null;
      final file = await plain.open();
      try {
        while (!(cancel?.isCancelled ?? false)) {
          final pcm = await file.read(_piece);
          if (pcm.isEmpty) {
            isOver = true;
            return await sound.finish();
          }
          await sound.hear(pcm);
        }
        return null;
      } finally {
        await file.close();
      }
    } on Exception catch (error) {
      _log.warning('A recording was not heard: ${kindOf(error)}');
      return null;
    } finally {
      if (!isOver) await sound.drop();
      if (plain.existsSync()) await plain.delete();
    }
  }

  Future<HeardSound?> _begin(
    String language,
    Future<HeardSound> Function(OpenEar ear, String code) begin,
  ) async {
    await _ready;
    final pack = _packFor(language);
    if (!_isOn.value || !_isAble || pack == null || !_store.has(pack)) {
      return null;
    }
    _users++;
    _closing?.cancel();
    try {
      final ear = await _opening.run(() => _earFor(pack.model));
      return _Used(await begin(ear, pack.code), _release);
    } on Exception catch (error) {
      _log.warning('The model does not listen: ${kindOf(error)}');
      _release();
      return null;
    }
  }

  Future<OpenEar> _earFor(TinyAsrFile model) async {
    if (_open case final open? when open.model == model.name) return open.ear;
    // Whoever still listens in the other language loses it; there is one user.
    _close();
    final ear = await _ear.open(
      model: _store.fileOf(model).path,
      voice: _store.fileOf(_store.voice).path,
    );
    _open = (model: model.name, ear: ear);
    return ear;
  }

  void _release() {
    if (--_users > 0) return;
    if (_isOn.value) {
      _closing = _timers(_rest, _close);
    } else {
      _close();
    }
  }

  void _close() {
    _closing?.cancel();
    _open?.ear.close();
    _open = null;
  }

  Future<void> close() async {
    _loading?.cancel();
    await _ended;
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    _close();
    _state.close();
  }
}

/// Says when the model is not needed any more.
final class _Used implements HeardSound {
  _Used(this._sound, this._onEnd);

  final HeardSound _sound;
  final void Function() _onEnd;

  @override
  Future<String> hear(Uint8List pcm) => _sound.hear(pcm);

  @override
  Future<String> finish() => _sound.finish().whenComplete(_onEnd);

  @override
  Future<void> drop() async {
    try {
      await _sound.drop();
    } on NativeException {
      // It is closed already.
    } finally {
      _onEnd();
    }
  }
}
