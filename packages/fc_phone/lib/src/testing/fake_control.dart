import 'dart:async';
import 'dart:io';

import 'package:fc_core/fc_core.dart';

import '../phone/ability.dart';
import '../phone/phone.dart';
import '../phone/phone_error.dart';
import '../phone/pictures.dart';

/// One thing that was asked of a fake phone.
final class PhoneCall {
  const PhoneCall(this.name, [this.arguments = const {}]);

  /// The member of the phone, such as `calendars.events` or `doors.open`.
  final String name;
  final Map<String, Object?> arguments;

  @override
  String toString() => '$name $arguments';
}

/// What all parts of a fake phone share: the log, the permissions, the
/// obstacles and the temporary files.
final class FakeControl {
  FakeControl({required this.clock, required this.abilities});

  final Clock clock;
  final Set<PhoneAbility> abilities;
  final List<PhoneCall> calls = [];
  final Map<PhoneAbility, PermissionState> permissions = {};

  final Map<String, ({Exception error, int? times})> _failures = {};
  final Map<String, Completer<void>> _holds = {};
  Directory? _directory;
  int _files = 0;
  int _ids = 0;

  PermissionState permission(PhoneAbility ability) =>
      permissions[ability] ?? PermissionState.granted;

  String nextId(String prefix) => '$prefix-${++_ids}';

  void fail(String call, Exception error, {int? times}) =>
      _failures[call] = (error: error, times: times);

  void heal(String call) => _failures.remove(call);

  Completer<void> hold(String call) => _holds[call] = Completer<void>();

  /// Records a call, waits while it is held, and throws what the real phone
  /// would throw: a set failure, or a missing ability or permission.
  Future<void> enter(
    String call, {
    Map<String, Object?> arguments = const {},
    PhoneAbility? of,
    bool needsPermission = true,
    CancelToken? cancel,
  }) async {
    calls.add(PhoneCall(call, arguments));
    cancel?.throwIfCancelled();
    final held = _holds[call];
    if (held != null) {
      await (cancel == null ? held.future : cancel.race(held.future));
    }
    if (_failures[call] case (:final error, :final times)) {
      if (times != null) {
        if (times <= 1) {
          _failures.remove(call);
        } else {
          _failures[call] = (error: error, times: times - 1);
        }
      }
      throw error;
    }
    if (of == null) return;
    if (!abilities.contains(of)) {
      throw PhoneUnavailable(
        Obstacle.unsupported,
        'This phone does not offer ${of.words}.',
      );
    }
    final state = permission(of);
    if (needsPermission &&
        state != PermissionState.granted &&
        state != PermissionState.limited) {
      throw PhoneUnavailable(
        Obstacle.notAllowed,
        'The app may not use ${of.words}.',
      );
    }
  }

  Directory get directory =>
      _directory ??= Directory.systemTemp.createTempSync('fake_phone_');

  /// A new temporary file that belongs to whoever gets it.
  PhoneFile file(
    List<int> bytes, {
    required String name,
    required String mimeType,
    int? width,
    int? height,
    Duration? duration,
    DateTime? takenAt,
    bool isNamed = true,
  }) {
    // The name may be anything; only the file on disk needs a sound one.
    final path = '${directory.path}/${++_files}.tmp';
    File(path).writeAsBytesSync(bytes);
    return PhoneFile(
      path: path,
      mimeType: mimeType,
      name: isNamed ? name : null,
      width: width,
      height: height,
      duration: duration,
      takenAt: takenAt,
    );
  }

  /// The temporary files nobody has moved or deleted.
  List<String> get leftovers {
    final directory = _directory;
    if (directory == null || !directory.existsSync()) return const [];
    return [for (final entry in directory.listSync()) entry.path]..sort();
  }

  void dispose() {
    final directory = _directory;
    if (directory != null && directory.existsSync()) {
      directory.deleteSync(recursive: true);
    }
    _directory = null;
  }
}
