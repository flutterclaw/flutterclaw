import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:fc_client/fc_client.dart';
import 'package:fc_native/fc_native.dart'
    show
        NativeBackgroundLimits,
        NativeException,
        NativeExit,
        NativeFile,
        NativeServiceRun;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../../app/services/outside.dart';
import '../camera/temp_files.dart';
import '../error_kind.dart';
import 'app_return.dart';
import 'browser_sheet.dart';
import 'code_scanner.dart';
import 'file_picking.dart';
import 'file_types.dart';
import 'handed_files.dart';
import 'links.dart';
import 'picture_note.dart';
import 'service_story.dart';
import 'share_sheet.dart';

final Logger _log = Logger('app.device.outside');

/// The size of a picture or null, such as for a video.
typedef MeasurePicture = Future<(int, int)?> Function(String path);

/// [Outside] of a real phone.
final class PhoneOutside implements Outside {
  PhoneOutside({
    required this._files,
    required this._sheet,
    required this._openSettings,
    required this._browser,
    required this._pickers,
    this._limits,
    this._askForBackground,
    this._lastExit,
    this._serviceRun,
    this._canPaste,
    this._pasted,
    this._copySecret,
    this._note,
    this._keepAwake,
    this._dim,
    this._openAddress = openWithSystem,
    this._measure = measurePicture,
    this._now = DateTime.now,
    this._pauses = const [
      Duration.zero,
      Duration(seconds: 1),
      Duration(seconds: 2),
      Duration(seconds: 4),
    ],
    AppReturn Function()? appReturn,
  }) : _appReturn = appReturn ?? AppReturn.new;

  /// More than this is not held in memory to save it.
  static const int _mostInMemory = 64 << 20;

  /// An older end of the app explains nothing that the user wonders about.
  static const Duration _recent = Duration(days: 3);

  final TemporaryFiles _files;
  final ShareSheet _sheet;
  final Future<void> Function() _openSettings;

  /// What the system does to work in the background. Null where nobody can ask.
  final Future<NativeBackgroundLimits> Function()? _limits;

  /// Null where the system knows no such question.
  final Future<void> Function()? _askForBackground;

  /// How the process before this one ended. Null where nobody can ask.
  final Future<NativeExit?> Function()? _lastExit;

  /// Null where no service can run.
  final Future<NativeServiceRun?> Function()? _serviceRun;
  final BrowserSheet _browser;
  final SystemPickers _pickers;

  /// Whether [_pasted] would find something. Null where nobody can tell.
  final Future<bool> Function()? _canPaste;

  /// Copies the pictures and files on the clipboard to a directory. Null where
  /// nobody can read them.
  final Future<List<NativeFile>> Function(String directory)? _pasted;

  /// Marks what it copies as secret. Null where nobody can do that.
  final Future<void> Function(String text)? _copySecret;

  /// Null where nobody can do that.
  final Future<void> Function({required bool isOn})? _keepAwake;

  /// Null where nobody can do that.
  final Future<void> Function({required bool isOn})? _dim;

  /// Null where the system never ends an app that waits for a picture.
  final PictureNote? _note;

  /// Before each look for a lost picture. The plugin copies and turns it while
  /// the app starts, and does not say when it is done.
  final List<Duration> _pauses;
  final OpenAddress _openAddress;
  final MeasurePicture _measure;
  final AppReturn Function() _appReturn;
  final DateTime Function() _now;

  @override
  Future<void> browse(Uri page) => _tried('browse', () async {
    if (!_isWeb(page)) throw const Trouble(TroubleKind.notAnAddress);
    try {
      return await _browser.show(page);
    } on Exception catch (error) {
      _log.info('No browser sheet: ${kindOf(error)}');
    }
    final back = _appReturn().wait();
    if (!await _openAddress(page)) {
      throw const Trouble(TroubleKind.unsupported, detail: 'No browser');
    }
    await back;
  });

  /// Closes the sheet of [browse], for a sign-in that is done.
  Future<void> closeBrowser() => _tried('close browser', _browser.close);

  static bool _isWeb(Uri address) =>
      (address.isScheme('http') || address.isScheme('https')) &&
      address.host.isNotEmpty;

  @override
  Future<bool> open(Uri address) => _tried('open', () => _openAddress(address));

  @override
  Future<void> openSystemSettings() => _tried('settings', _openSettings);

  @override
  Future<void> askForBackground() => _tried('background', () async {
    if (_askForBackground case final ask?) return ask();
    throw const Trouble(TroubleKind.unsupported);
  });

  @override
  Future<bool?> isFreeInBackground() async {
    try {
      final limits = await _limits?.call();
      return limits == null
          ? null
          : limits.isExemptFromBatteryOptimization &&
                !limits.isBackgroundRestricted;
    } on Exception catch (error) {
      _log.info('No background limits: ${kindOf(error)}');
      return null;
    }
  }

  @override
  Future<void> keepScreenOn({required bool isOn}) =>
      _tried('screen on', () async => _keepAwake?.call(isOn: isOn));

  @override
  Future<void> dimScreen({required bool isOn}) =>
      _tried('screen dim', () async => _dim?.call(isOn: isOn));

  @override
  Future<ServiceRun?> serviceRun() async {
    try {
      final run = await _serviceRun?.call();
      return run == null ? null : ServiceStory.of(run, await _findExit());
    } on Exception catch (error) {
      _log.info('Nothing known about the service: ${kindOf(error)}');
      return null;
    }
  }

  Future<NativeExit?> _findExit() async {
    try {
      return await _lastExit?.call();
    } on Exception catch (error) {
      _log.info('No reason for the last end: ${kindOf(error)}');
      return null;
    }
  }

  @override
  Future<UnwantedStop?> lastUnwantedStop() async {
    final exit = await _findExit();
    if (exit == null || !exit.wasInService) return null;
    final at = DateTime.fromMillisecondsSinceEpoch(exit.atMillis);
    final reason = switch (exit.reason) {
      'memory' => StopReason.memory,
      'crash' || 'anr' => StopReason.failure,
      'system' => StopReason.system,
      _ => null,
    };
    if (reason == null || _now().difference(at) > _recent) return null;
    return UnwantedStop(at, reason);
  }

  @override
  Future<List<ChatFile>> pickPhotos({bool several = true, ChatRef? chat}) =>
      _tried(
        'pick photos',
        () async =>
            _taken(await _noting(chat, () => _pickers.media(several: several))),
      );

  @override
  Future<ChatFile?> takePicture({ChatRef? chat}) async {
    try {
      final photo = await _tried(
        'take picture',
        () => _noting(chat, _pickers.photo),
        isCamera: true,
      );
      if (photo == null) return null;
      return (await _tried('take picture', () => _taken([photo]))).firstOrNull;
    } on _NoCamera {
      return null;
    }
  }

  Future<T> _noting<T>(ChatRef? chat, Future<T> Function() pick) =>
      _note?.during(chat, pick) ?? pick();

  @override
  Future<LostPictures?> lostPictures() async {
    final note = _note;
    if (note == null) return null;
    final chat = note.chat;
    final picks = note.picks;
    try {
      for (final pause in _pauses) {
        await Future<void>.delayed(pause);
        // Whoever picks again has seen that the first one did not arrive.
        if (note.picks != picks) return null;
        final lost = await _pickers.lost();
        if (chat == null) {
          // Of an agent, whose turn is over.
          for (final file in lost) {
            await discard(file.path);
          }
          return null;
        }
        if (lost.isNotEmpty) return (chat: chat, files: await _taken(lost));
      }
    } on Exception catch (error) {
      _log.info('No lost picture: ${kindOf(error)}');
    } finally {
      if (note.picks == picks) note.clear();
    }
    return null;
  }

  @override
  Future<List<ChatFile>> pickFiles({bool several = true}) => _tried(
    'pick files',
    () async => _taken(await _pickers.files(several: several)),
  );

  @override
  Future<bool> canPasteFiles() async {
    try {
      return await _canPaste?.call() ?? false;
    } on Exception catch (error) {
      _log.info('No answer about the clipboard: ${kindOf(error)}');
      return false;
    }
  }

  @override
  Future<List<ChatFile>> pasteFiles() => _tried('paste', () async {
    final read = _pasted;
    if (read == null) return const [];
    final directory = p.dirname(await _files.reserve('pasted'));
    return _taken([
      for (final file in await read(directory))
        ChosenFile(path: file.path, name: file.name, mimeType: file.mimeType),
    ]);
  });

  @override
  Future<void> copySecret(String text) => _tried(
    'copy a secret',
    () => switch (_copySecret) {
      final copy? => copy(text),
      null => Clipboard.setData(ClipboardData(text: text)),
    },
  );

  /// Moves what a plugin has made to files of ours, which stay for a day.
  Future<List<ChatFile>> _taken(List<ChosenFile> chosen) async => [
    for (final file in chosen) await _take(file),
  ];

  Future<ChatFile> _take(ChosenFile chosen) async {
    final path = await _files.adopt(chosen.path, chosen.name);
    final size = await File(path).length();
    final type = chosen.mimeType ?? mimeTypeOf(chosen.name);
    final measures = type.startsWith('image/') ? await _measure(path) : null;
    return LocalFile(
      // Every file has a directory of its own, so the path names the bytes.
      id: path,
      name: chosen.name,
      mimeType: type,
      path: path,
      size: size,
      width: measures?.$1,
      height: measures?.$2,
      read: (path) => File(path).openRead(),
    );
  }

  @override
  Future<void> share({
    String? text,
    List<ChatFile> files = const [],
    BuildContext? from,
  }) {
    final origin = _boundsOf(from);
    return _tried('share', () async {
      if ((text ?? '').isEmpty && files.isEmpty) return;
      await _sheet.show(text: text, paths: await _written(files), from: origin);
    });
  }

  Future<List<String>> _written(List<ChatFile> files) async {
    final names = distinctNames([
      for (final file in files) plainName(file.name),
    ]);
    return [
      for (final (i, file) in files.indexed) await _write(file, names[i]),
    ];
  }

  Future<String> _write(ChatFile file, String name) async {
    final path = await _files.reserve(name);
    try {
      await file.open().pipe(File(path).openWrite());
    } on Object {
      await discard(path);
      rethrow;
    }
    return path;
  }

  /// Where [button] is in the window, for the arrow of the sheet on an iPad.
  static Rect? _boundsOf(BuildContext? button) {
    final box = button?.findRenderObject();
    if (box is! RenderBox || !box.hasSize || box.size.isEmpty) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  @override
  Future<bool> save(ChatFile file) => _tried('save', () async {
    final name = plainName(file.name);
    if (_pickers.savesInPieces) {
      return _pickers.save(
        name: name,
        mimeType: file.mimeType,
        data: file.open().map(_bytes),
      );
    }
    final path = await _write(file, name);
    // The sheet can save files as well, and reads them itself.
    if (await File(path).length() > _mostInMemory) {
      return _sheet.show(paths: [path]);
    }
    try {
      return await _pickers.save(
        name: name,
        mimeType: file.mimeType,
        data: File(path).openRead().map(_bytes),
      );
    } finally {
      await discard(path);
    }
  });

  static Uint8List _bytes(List<int> data) =>
      data is Uint8List ? data : Uint8List.fromList(data);

  @override
  Widget scanner({
    required ValueChanged<String> onCode,
    required ValueChanged<ScannerObstacle> onObstacle,
  }) => CodeScanner(onCode: onCode, onObstacle: onObstacle);

  /// Turns what plugins throw into a [Trouble].
  static Future<T> _tried<T>(
    String what,
    Future<T> Function() call, {
    bool isCamera = false,
  }) async {
    try {
      return await call();
    } on Trouble {
      rethrow;
    } on Exception catch (error) {
      final code = switch (error) {
        PlatformException(:final code) => code,
        NativeException(:final code) => code.name,
        ShareSheetOpen() => 'already_active',
        MissingPluginException() => 'unsupported',
        _ => '${error.runtimeType}',
      };
      if (isCamera && code == 'no_available_camera') throw const _NoCamera();
      _log.warning('$what: $code');
      throw Trouble(switch (code) {
        'already_active' || 'multiple_request' => TroubleKind.busy,
        'camera_access_denied' ||
        'camera_access_restricted' ||
        'photo_access_denied' ||
        'photo_access_restricted' => TroubleKind.notAllowed,
        'notFound' => TroubleKind.notFound,
        'tooLarge' => TroubleKind.tooLarge,
        'unsupported' ||
        'explorer_not_found' ||
        'NO_ACTIVITY' => TroubleKind.unsupported,
        _ => TroubleKind.broken,
      }, detail: '$what: $code');
    }
  }
}

final class _NoCamera implements Exception {
  const _NoCamera();
}

/// Reads the size out of the file, with the decoder of the system.
Future<(int, int)?> measurePicture(String path) async {
  try {
    final buffer = await ui.ImmutableBuffer.fromFilePath(path);
    try {
      final picture = await ui.ImageDescriptor.encoded(buffer);
      final size = (picture.width, picture.height);
      picture.dispose();
      return size;
    } finally {
      buffer.dispose();
    }
  } on Exception catch (error) {
    _log.fine('A picture without a size: ${kindOf(error)}');
    return null;
  }
}
