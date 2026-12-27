import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../http/llm_http.dart';
import '../model/error.dart';
import '../provider/backend.dart';
import 'model_registry.dart';
import 'model_snapshot.g.dart';
import 'model_table.dart';
import 'models_dev.dart';

final Logger _log = Logger('fc.llm.catalog');

/// Keeps the public model data fresh.
///
/// The source is several megabytes, so it is fetched at most once a day, never
/// over a metered connection, and only if it changed. What is kept on disk is
/// the small table made from it.
final class CatalogUpdater {
  CatalogUpdater({
    required this._http,
    required this._registry,
    required this._environment,
    required this._clock,
    required this._url,
    required this._directory,
  });

  static const Duration _maxAge = Duration(days: 1);
  static const Duration _pauseAfterFailure = Duration(minutes: 5);
  static const int _maxBytes = 40 * 1024 * 1024;

  /// Fewer models than this mean that the data has changed its shape.
  static const int _minModels = 50;

  /// Names the data built into this version of the app. A file written by
  /// another version is not used: after an update it would hide newer models,
  /// for good on a device that is never on Wi-Fi.
  static final String _bundle = '${sha256.convert(utf8.encode(modelSnapshot))}'
      .substring(0, 16);

  final LlmHttp _http;
  final ModelRegistry _registry;
  final LlmEnvironment _environment;
  final Clock _clock;
  final Uri _url;
  final String? _directory;
  final CancelToken _closed = CancelToken();
  Future<void>? _running;
  bool _isLoaded = false;
  String? _etag;
  DateTime? _checkedAt;
  DateTime? _failedAt;

  File? get _file =>
      _directory == null ? null : File('$_directory/models_catalog.txt');

  /// Never throws, and joins a refresh that is already running.
  Future<void> refresh() => _running ??= _refresh().whenComplete(() {
    _running = null;
  });

  Future<void> _refresh() async {
    try {
      await _load();
      final now = _clock.now();
      if (_isWithin(_maxAge, _checkedAt, now) ||
          _isWithin(_pauseAfterFailure, _failedAt, now) ||
          _closed.isCancelled ||
          !_environment.isOnline ||
          _environment.isMetered) {
        return;
      }
      await _download(now);
      _failedAt = null;
    } on Exception catch (error) {
      _failedAt = _clock.now();
      if (!_closed.isCancelled) {
        _log.info('Model data not refreshed: ${redactSecrets('$error')}');
      }
    }
  }

  /// Whether [then] was less than [span] ago. A time in the future comes from
  /// a clock that has been corrected since, and does not count.
  static bool _isWithin(Duration span, DateTime? then, DateTime now) =>
      then != null && !then.isAfter(now) && now.difference(then) < span;

  Future<void> _download(DateTime now) async {
    final response = await _http.send(
      WireRequest('GET', _url, headers: {'if-none-match': ?_etag}),
      cancel: _closed,
      timeout: const Duration(seconds: 30),
    );
    if (response.status == HttpStatus.notModified) {
      await response.readText();
      _checkedAt = now;
      await _save(await _file?.readAsString() ?? '', isWholeFile: true);
      return;
    }
    final text = await response.readText(
      maxBytes: _maxBytes,
      limit: const Duration(minutes: 5),
    );
    if (!response.isSuccess) {
      throw LlmException(
        LlmFailure.serverError,
        'HTTP status ${response.status}',
      );
    }
    final (table, count) = await _parse(text);
    if (count < _minModels) {
      throw FormatException('Only $count models in the downloaded data');
    }
    _registry.useRefreshed(ModelTable(table));
    _etag = response.headers['etag'];
    _checkedAt = now;
    await _save(table);
  }

  /// Decoding takes long enough to stutter an animation, so it happens on
  /// another isolate. Static, to send nothing but the text there.
  static Future<(String, int)> _parse(String text) => Isolate.run(() {
    final json = tryDecodeJsonObject(text);
    if (json == null) throw const FormatException('Not a JSON object');
    final models = readModelsDev(json);
    final count = models.values.fold(0, (sum, list) => sum + list.length);
    return (encodeTable(models), count);
  });

  Future<void> _load() async {
    final file = _file;
    if (_isLoaded || file == null) return;
    _isLoaded = true;
    final String text;
    try {
      text = await file.readAsString();
    } on FileSystemException {
      return; // Never downloaded.
    }
    final end = text.indexOf('\n');
    final head = end < 0 ? null : tryDecodeJsonObject(text.substring(0, end));
    final table = ModelTable(end < 0 ? '' : text.substring(end + 1));
    if (head == null || table.isEmpty || head['bundle'] != _bundle) return;
    _etag = head.str('etag');
    _checkedAt = DateTime.tryParse(head.str('checked_at') ?? '');
    _registry.useRefreshed(table);
  }

  /// Writes next to the old file and swaps them, so that a crash leaves one
  /// good file.
  Future<void> _save(String content, {bool isWholeFile = false}) async {
    final file = _file;
    if (file == null) return;
    final table = isWholeFile
        ? content.substring(content.indexOf('\n') + 1)
        : content;
    final head = jsonEncode({
      'etag': _etag,
      'checked_at': _checkedAt?.toIso8601String(),
      'bundle': _bundle,
    });
    await file.parent.create(recursive: true);
    final next = File('${file.path}.new');
    await next.writeAsString('$head\n$table', flush: true);
    await next.rename(file.path);
  }

  void close() {
    if (!_closed.isCancelled) _closed.cancel('closed');
  }
}
