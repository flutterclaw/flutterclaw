import 'dart:async';
import 'dart:io';

import 'package:fc_client/fc_client.dart' show LiveValue, Trouble, TroubleKind;
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_native/fc_native.dart';
import 'package:fc_runtime/fc_runtime.dart' show WorkLease;
import 'package:logging/logging.dart';

import '../../app/services/open_models.dart';
import '../built_in/native_answer.dart';
import '../host_failure.dart';
import 'open_model_file.dart';
import 'open_model_store.dart';

final Logger _log = Logger('host.openmodels');

/// The open models on this phone, for the agents and for the screens.
final class PhoneOpenModels implements OpenModels {
  PhoneOpenModels(
    this._native, {
    required this._store,
    required this._freeSpace,
    required this._isAndroid,
    this._files = openModelFiles,
  });

  final NativeBuiltIn _native;
  final OpenModelStore _store;

  /// Null when the phone does not tell.
  final Future<int?> Function() _freeSpace;
  final bool _isAndroid;
  final List<OpenModelFile> _files;

  /// Called when another model is there, or one is not there any more.
  void Function() onChanged = () {};

  /// Time to download while the app is not on the screen.
  Future<WorkLease> Function()? hold;

  /// Shows how far a download is where the system shows it.
  void Function(int done, int total)? onProgress;

  /// What the phone needs to go on working.
  static const int _reserve = 500 * 1000 * 1000;

  /// A connection that gives less than this before it breaks gives nothing.
  static const int _worthIt = 1 << 20;

  final Map<String, _Fetching> _fetching = {};
  final Map<String, DownloadTrouble> _troubles = {};

  /// Downloads that broke off and can go on by themselves.
  final Set<String> _brokenOff = {};
  List<OpenModelFile> _able = const [];
  int _memory = 0;
  bool _isClosed = false;

  @override
  final LiveValue<List<OpenModelView>> all = LiveValue(const []);

  /// For the agents.
  List<PhoneModelState> get states => _states;
  List<PhoneModelState> _states = const [];

  PhoneModelState _toldOf(OpenModelFile file, OpenModelState state) =>
      PhoneModelState(
        id: file.id,
        name: file.name,
        readiness: switch (state) {
          OpenModelReady() => PhoneModelReadiness.ready,
          OpenModelMissing() => PhoneModelReadiness.missing,
          _ => PhoneModelReadiness.loading,
        },
        contextWindow: file.windowFor(_memory),
        seesImages: file.seesImages,
        provider: downloadedProviderId,
      );

  /// Learns which ones this phone can run. That does not change.
  Future<void> look() async {
    try {
      final ability = await _native.openModelAbility();
      if (_isClosed || !ability.isPossible) return;
      _memory = ability.memoryBytes;
      _able = [
        for (final file in _files)
          if (file.windowFor(ability.memoryBytes) > 0) file,
      ];
      _show();
    } on NativeException catch (error) {
      _log.info('The phone does not tell whether it runs models: $error');
    }
  }

  void _show() {
    if (_isClosed) return;
    final before = _states;
    all.value = [
      for (final file in _able)
        OpenModelView(
          id: file.id,
          name: file.name,
          maker: file.maker,
          bytes: file.bytes,
          state: _stateOf(file),
        ),
    ];
    _states = [
      for (final (index, file) in _able.indexed)
        _toldOf(file, all.value[index].state),
    ];
    final isSame =
        before.length == _states.length &&
        before.indexed.every((entry) => entry.$2 == _states[entry.$1]);
    if (!isSame) onChanged();
  }

  OpenModelState _stateOf(OpenModelFile file) {
    if (_fetching[file.id] case final fetching?) {
      final done = fetching.done;
      return done == null
          ? const OpenModelChecking()
          : OpenModelLoading(done / file.bytes);
    }
    if (_store.has(file)) return const OpenModelReady();
    return OpenModelMissing(
      done: _store.doneOf(file) / file.bytes,
      trouble: _troubles[file.id],
    );
  }

  OpenModelFile? _fileOf(String id) =>
      _able.where((file) => file.id == id).firstOrNull;

  @override
  Future<void> fetch(String id) async {
    final file = _fileOf(id);
    if (file == null || _store.has(file)) return;
    if (_fetching[id] case final running?) return running.ended.future;
    final fetching = _fetching[id] = _Fetching(_store.doneOf(file));
    _troubles.remove(id);
    _brokenOff.remove(id);
    _show();
    WorkLease? lease;
    try {
      lease = await _held();
      await _fetch(file, fetching);
      _log.info('${file.id} is here');
    } on DownloadPaused {
      // The user wanted it so.
    } on Exception catch (error) {
      _log.warning('${file.id} was not downloaded: ${error.runtimeType}');
      if (error is HttpException) _brokenOff.add(id);
      _troubles[id] = error is FileSystemException
          ? DownloadTrouble.noSpace
          : DownloadTrouble.connection;
    } finally {
      _fetching.remove(id);
      _show();
      fetching.ended.complete();
      await lease?.release();
    }
  }

  Future<WorkLease?> _held() async {
    try {
      return await hold?.call();
    } on HostFailure {
      // Then it goes on for as long as the app is open.
      return null;
    }
  }

  Future<void> _fetch(OpenModelFile file, _Fetching fetching) async {
    final free = await _freeSpace();
    final needed = file.bytes - _store.doneOf(file) + file.prepared + _reserve;
    if (free != null && free < needed) {
      throw const FileSystemException('No room for the model');
    }
    while (true) {
      final before = _store.doneOf(file);
      try {
        return await _store.fetch(
          file,
          paused: fetching.paused.future,
          onProgress: (done) => _progress(file, fetching, done),
        );
      } on HttpException {
        // The network has changed on the way, for example.
        if (_store.doneOf(file) - before < _worthIt) rethrow;
      }
    }
  }

  void _progress(OpenModelFile file, _Fetching fetching, int? done) {
    int percentOf(int? done) => done == null ? -1 : done * 100 ~/ file.bytes;
    final isNew = percentOf(done) != percentOf(fetching.done);
    fetching.done = done;
    if (!isNew) return;
    onProgress?.call(done ?? file.bytes, file.bytes);
    _show();
  }

  /// The user is back in the app. Goes on with what broke off without them.
  void comeBack() {
    _brokenOff.toList().forEach((id) => unawaited(fetch(id)));
  }

  @override
  void pause(String id) {
    if (_fetching[id]?.paused case final paused? when !paused.isCompleted) {
      paused.complete();
    }
  }

  @override
  Future<void> delete(String id) async {
    final file = _fileOf(id);
    if (file == null) return;
    pause(id);
    await _fetching[id]?.ended.future;
    _troubles.remove(id);
    _brokenOff.remove(id);
    try {
      await _native.closeOpenModel();
      await _store.delete(file);
    } on FileSystemException catch (error) {
      throw Trouble(TroubleKind.broken, detail: error.message);
    } finally {
      _show();
    }
  }

  Future<void> deleteAll() async {
    for (final file in _able) {
      await delete(file.id);
    }
  }

  @override
  Future<OpenModelPace> measure(String id) async {
    OpenModelSpeed? speed;
    final request = PhoneModelRequest(
      model: ModelRef(downloadedProviderId, id),
      system: '',
      turns: const [
        PhoneModelTurn(
          LlmRole.user,
          'Write a story about a fox who learns to swim, in about 150 words.',
        ),
      ],
      tools: const [],
      maxOutputTokens: 200,
    );
    try {
      await answer(request, onSpeed: (now) => speed = now).drain<void>();
    } on LlmException catch (error) {
      throw Trouble(TroubleKind.broken, detail: error.message);
    }
    final measured = speed;
    if (measured == null) throw const Trouble(TroubleKind.broken);
    return OpenModelPace(
      loading: Duration(milliseconds: measured.loadMs),
      first: Duration(milliseconds: measured.firstMs),
      tokensPerSecond: measured.writtenPerSecond,
    );
  }

  Stream<PhoneModelEvent> answer(
    PhoneModelRequest request, {
    void Function(OpenModelSpeed speed)? onSpeed,
  }) async* {
    LlmException? trouble() => phoneModelTrouble(
      states.where((state) => state.ref == request.model).firstOrNull,
      provider: downloadedProviderId,
    );
    if (trouble() case final trouble?) throw trouble;
    final file = _fileOf(request.model.model)!;
    final prepared = _store.preparedOf(file);
    await prepared.create(recursive: true);
    yield* answerOf(
      _native,
      request,
      trouble: () async => trouble(),
      openModel: OpenModel(
        path: _store.fileOf(file).path,
        cacheDirectory: prepared.path,
        contextWindow: file.windowFor(_memory),
        seesImages: file.seesImages,
        looksAhead: _isAndroid
            ? file.looksAheadOnAndroid
            : file.looksAheadOnApple,
        topK: file.topK,
        topP: file.topP,
        temperature: file.temperature,
      ),
      onSpeed: (speed) {
        _log.info(
          '${file.id}: loaded in ${speed.loadMs} ms, first word after '
          '${speed.firstMs} ms, reads ${speed.readPerSecond.round()} and '
          'writes ${speed.writtenPerSecond.round()} tokens per second',
        );
        onSpeed?.call(speed);
      },
    );
  }

  void close() {
    _isClosed = true;
    _fetching.keys.toList().forEach(pause);
    all.close();
  }
}

final class _Fetching {
  _Fetching(this.done);

  /// Bytes that are here. Null once all of them are being checked.
  int? done;
  final Completer<void> paused = Completer();
  final Completer<void> ended = Completer();
}
