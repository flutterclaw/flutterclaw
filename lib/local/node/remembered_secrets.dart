import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart' show CancelToken, Mutex, Phrases;
import 'package:fc_llm/fc_llm.dart' show PhoneModel;
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';

final Logger _log = Logger('app.secrets');

/// The keychain, with a note of the names that are in it. A keychain does not
/// tell them, and a backup and the end of everything need all of them.
///
/// A name is noted before its secret is stored and forgotten after it is
/// deleted, so none is ever missing.
final class RememberedSecrets implements SecretStore {
  RememberedSecrets(this._secrets, {required this._path});

  final SecretStore _secrets;

  /// The file with the names.
  final String _path;
  final Mutex _changing = Mutex();
  Set<String>? _names;

  Future<Set<String>> get names async => {...await _load()};

  @override
  Future<String?> read(String name) => _secrets.read(name);

  @override
  Future<void> write(String name, String value) => _changing.run(() async {
    final names = await _load();
    if (!names.contains(name)) await _save({...names, name});
    await _secrets.write(name, value);
  });

  @override
  Future<void> delete(String name) => _changing.run(() async {
    await _secrets.delete(name);
    final names = await _load();
    if (names.contains(name)) await _save({...names}..remove(name));
  });

  Future<Set<String>> _load() async {
    if (_names case final names?) return names;
    final file = File(_path);
    var names = <String>{};
    if (file.existsSync()) {
      try {
        names = {
          for (final name
              in jsonDecode(await file.readAsString()) as List<Object?>)
            if (name is String) name,
        };
      } on FormatException {
        _log.warning('The names of the secrets cannot be read');
      }
    }
    return _names ??= names;
  }

  Future<void> _save(Set<String> names) async {
    final next = File('$_path.new');
    await next.parent.create(recursive: true);
    await next.writeAsString(jsonEncode([...names]), flush: true);
    await next.rename(_path);
    _names = names;
  }
}

/// The phone as the agent sees it, with other [secrets].
final class HostWithSecrets implements HostServices {
  const HostWithSecrets(this._host, {required this.secrets});

  final HostServices _host;

  @override
  final SecretStore secrets;

  @override
  HostToolProvider get tools => _host.tools;

  @override
  ShellExecutor? get shell => _host.shell;

  @override
  WorkLeases get leases => _host.leases;

  @override
  WakeScheduler get wakes => _host.wakes;

  @override
  PlaceWatcher get places => _host.places;

  @override
  HostNotifier get notifier => _host.notifier;

  @override
  DeviceStatus get status => _host.status;

  @override
  SpeechSynthesis? get speechSynthesis => _host.speechSynthesis;

  @override
  PhoneModel get phoneModel => _host.phoneModel;

  @override
  Future<String?> transcribe(
    String path, {
    required String mimeType,
    String? language,
    CancelToken? cancel,
  }) => _host.transcribe(
    path,
    mimeType: mimeType,
    language: language,
    cancel: cancel,
  );

  @override
  Future<Uint8List?> copyPicture(
    String path, {
    required int maxSide,
    CancelToken? cancel,
  }) => _host.copyPicture(path, maxSide: maxSide, cancel: cancel);

  @override
  Phrases get phrases => _host.phrases;

  @override
  Stream<DeviceStatus> get statusChanges => _host.statusChanges;
}
