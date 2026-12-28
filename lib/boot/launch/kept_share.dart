import 'dart:convert';
import 'dart:io';

import 'package:fc_client/fc_client.dart' show ChatFile, ChatMessage, LocalFile;
import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

import '../../app/state/joined_drafts.dart';
import '../../device/camera/temp_files.dart';
import '../../device/outside/handed_files.dart';

final Logger _log = Logger('app.launch');

/// What somebody shared or asked while there was no agent to give it to. It
/// waits on the disk, also when the app ends in the meantime.
final class KeptShare {
  KeptShare(this._directory);

  final Directory _directory;

  /// What could not be written, because the phone is full.
  ChatMessage _unwritten = const ChatMessage();

  File get _note => File(p.join(_directory.path, 'share.json'));

  bool get isEmpty => _unwritten.isEmpty && !_note.existsSync();

  /// The name of the agent it is for. Null for the usual one.
  String? get agent => _agent ?? _json.text('agent');
  String? _agent;

  JsonMap get _json {
    try {
      if (_note.existsSync()) {
        return tryDecodeJsonObject(_note.readAsStringSync()) ?? const {};
      }
    } on FileSystemException catch (error) {
      _log.warning('A share cannot be read: ${error.osError?.errorCode}');
    }
    return const {};
  }

  /// Puts [message] behind what waits already, all of it for [agent] now.
  Future<void> add(ChatMessage message, {String? agent}) async {
    if (message.isEmpty) return;
    _agent = agent;
    final files = [...message.files];
    try {
      await _directory.create(recursive: true);
      for (final (i, file) in files.indexed) {
        files[i] = await _moved(file);
      }
      await _write(
        _read().followedBy(ChatMessage(text: message.text, files: files)),
      );
    } on FileSystemException catch (error) {
      _log.warning('A share is only in memory: ${error.osError?.errorCode}');
      _unwritten = _unwritten.followedBy(
        ChatMessage(text: message.text, files: files),
      );
    }
  }

  Future<ChatFile> _moved(ChatFile file) async {
    if (file is! LocalFile) return file;
    final path = p.join(_directory.path, newUuidHex());
    final first = File(file.path);
    try {
      await first.rename(path);
    } on FileSystemException {
      // On another file system.
      await first.copy(path);
      await discard(file.path);
    }
    return _local(path, name: file.name, type: file.mimeType, size: file.size!);
  }

  Future<void> _write(ChatMessage message) async {
    final next = File('${_note.path}.new');
    await next.writeAsString(
      jsonEncode({
        'agent': ?_agent,
        'text': message.text,
        'files': [
          // Without the directory, which changes with an update on iOS.
          for (final file in message.files.whereType<LocalFile>())
            {
              'file': p.basename(file.path),
              'name': file.name,
              'type': file.mimeType,
              'size': file.size,
            },
        ],
      }),
      flush: true,
    );
    await next.rename(_note.path);
  }

  ChatMessage _read() {
    final json = _json;
    return ChatMessage(
      text: json.text('text') ?? '',
      files: [
        for (final entry in json.objects('files'))
          if (entry.text('file') case final file?)
            _local(
              p.join(_directory.path, p.basename(file)),
              name: entry.text('name') ?? file,
              type: entry.text('type') ?? 'application/octet-stream',
              size: entry.integer('size') ?? 0,
            ),
      ],
    );
  }

  static LocalFile _local(
    String path, {
    required String name,
    required String type,
    required int size,
  }) => LocalFile(
    id: path,
    name: name,
    mimeType: type,
    path: path,
    size: size,
    read: (path) => File(path).openRead(),
  );

  /// Everything that waits, with its files among [files]. Call [clear] when it
  /// has arrived.
  Future<ChatMessage> take(TemporaryFiles files) async {
    final kept = _read();
    final taken = <ChatFile>[];
    for (final file in kept.files.whereType<LocalFile>()) {
      try {
        final path = await files.adopt(file.path, file.name);
        taken.add(
          _local(path, name: file.name, type: file.mimeType, size: file.size!),
        );
      } on FileSystemException catch (error) {
        _log.warning('A shared file is lost: ${error.osError?.errorCode}');
      }
    }
    return ChatMessage(text: kept.text, files: taken).followedBy(_unwritten);
  }

  Future<void> clear() async {
    _unwritten = const ChatMessage();
    _agent = null;
    try {
      if (_directory.existsSync()) await _directory.delete(recursive: true);
    } on FileSystemException catch (error) {
      _log.warning('A share stays: ${error.osError?.errorCode}');
    }
  }
}
