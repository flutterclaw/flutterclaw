import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:fc_client/fc_client.dart' show KeyStore;
import 'package:fc_core/fc_core.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../error_kind.dart';
import 'sign_in_seal.dart';

final Logger _log = Logger('app.device.sign_ins');

typedef SaveSignIns = Future<bool> Function(
  String name,
  SignIns signIns,
  DateTime savedAt,
);

/// The browser profiles of version 1, which are taken over once.
///
/// Its files stay as they are. When it ends in the middle it begins again: what
/// is there already is not touched.
final class OldSignIns {
  const OldSignIns({
    required this.directory,
    required this._done,
    required this._keys,
  });

  /// Below the directory of version 1.
  static const String folder = 'browser_profiles';
  static const String keyName = 'flutterclaw_browser_profile_key_v1';

  final Directory directory;

  /// Says that nothing is left to do.
  final File _done;
  final KeyStore _keys;

  /// Returns whether nothing is left to do. What cannot be used at all does not
  /// count, but what the phone could not read or write now does.
  Future<bool> bringOver({
    required bool Function(String name) has,
    required SaveSignIns save,
  }) async {
    if (!directory.existsSync() || _done.existsSync()) return true;
    final files = [
      for (final entity in directory.listSync())
        if (entity is File && entity.path.endsWith('.enc')) entity,
    ]..sort((a, b) => a.path.compareTo(b.path));
    final key = files.isEmpty ? null : _keyIn(await _keys.read(keyName));
    var taken = 0;
    var isDone = true;
    for (final file in files) {
      final name = p.basenameWithoutExtension(file.path);
      final isName = SignInShelf.isName(name);
      if (isName && has(name)) continue;
      try {
        final old = isName && key != null ? await _read(file, key) : null;
        if (old == null || !await save(name, old.signIns, old.savedAt)) {
          _log.warning('A browser profile of version 1 cannot be used');
        } else {
          taken++;
        }
      } on FileSystemException catch (error) {
        _log.warning(
          'A browser profile of version 1 is left: ${kindOf(error)}',
        );
        isDone = false;
      }
    }
    if (isDone) await _done.create(recursive: true);
    if (files.isNotEmpty) {
      _log.info('$taken of ${files.length} browser profiles taken over');
    }
    return isDone;
  }

  /// Deletes the profile [name], which would come along again otherwise. False
  /// when there is none.
  Future<bool> delete(String name) async {
    final file = File(p.join(directory.path, '$name.enc'));
    if (!file.existsSync()) return false;
    await file.delete();
    return true;
  }

  static List<int>? _keyIn(String? hex) =>
      hex != null && RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(hex)
      ? [
          for (var i = 0; i < 64; i += 2)
            int.parse(hex.substring(i, i + 2), radix: 16),
        ]
      : null;

  static Future<({SignIns signIns, DateTime savedAt})?> _read(
    File file,
    List<int> key,
  ) async {
    try {
      final size = await file.length();
      // Base64 makes three bytes four.
      if (size > SignInShelf.mostBytes * 3 ~/ 2) return null;
      final bytes = await file.readAsBytes();
      final modified = file.lastModifiedSync();
      return await Isolate.run(() => _opened(key, bytes, modified));
    } on FileSystemException {
      rethrow;
    } on Object catch (error) {
      // Whatever is in it, it must not stop the others.
      _log.info('A browser profile was not read: ${kindOf(error)}');
      return null;
    }
  }

  static Future<({SignIns signIns, DateTime savedAt})?> _opened(
    List<int> key,
    Uint8List bytes,
    DateTime modified,
  ) async {
    final json = await openOldSignIns(key, latin1.decode(bytes));
    final domains = json.object('domains');
    if (domains == null) return null;
    final signIns = SignIns.fromJson({
      'sites': [
        for (final MapEntry(key: host, :value) in domains.entries)
          if (asJsonMap(value) case final site?)
            {
              'origin': 'https://$host',
              'cookies': [
                for (final it in site.objects('cookies')) _cookieOf(it),
              ],
              // It only had that of the page on the screen, and left it empty
              // for all others.
              if (site.object('localStorage') case final kept?
                  when kept.isNotEmpty)
                'storage': kept,
            },
      ],
    });
    if (signIns.sites.isEmpty) return null;
    return (
      signIns: signIns,
      savedAt: DateTime.tryParse(json.str('created') ?? '') ?? modified,
    );
  }

  static JsonMap _cookieOf(JsonMap old) {
    final domain = old.str('domain') ?? '';
    return {
      'name': old['name'],
      'value': old['value'],
      // Without a dot in front it was for this host alone.
      if (domain.startsWith('.')) 'domain': domain.substring(1),
      'path': old['path'],
      'expires': old['expires'],
      'secure': old['secure'],
      'http_only': old['httpOnly'],
    };
  }
}
