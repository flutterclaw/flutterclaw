import 'dart:typed_data' show BytesBuilder;

import 'package:fc_client/fc_client.dart' show ChatFile;
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/parts/attempt.dart';
import '../../../app/services/app_services.dart';
import '../../../local/this_phone.dart';
import '../../../words/words.dart';
import 'agent_file.dart';
import 'changes.dart';
import 'known_agent.dart';
import 'revisions.dart';

/// What can be done with the files of an agent, on every page that shows them.
///
/// Asks what it has to, does it, and tells the pages to look again.
final class FileDeeds {
  const FileDeeds(this._context, this._ref, this._own);

  final BuildContext _context;
  final WidgetRef _ref;
  final OwnAgent _own;

  String get _id => _own.profile.id;
  PhoneAgents get _home => _own.home;

  /// The menu of [entry]. [onMoved] gets its new path, or null when it was
  /// deleted.
  List<FcAction> of(FileEntry entry, {ValueChanged<String?>? onMoved}) {
    final words = _context.words;
    return [
      if (!entry.isDirectory)
        FcAction(
          label: words.appShare,
          icon: FcIcon.share,
          onSelected: () => share(entry),
        ),
      FcAction(
        label: words.appRename,
        icon: FcIcon.edit,
        onSelected: () async {
          final path = await rename(entry);
          if (path != null) onMoved?.call(path);
        },
      ),
      delete(entry, onDeleted: () => onMoved?.call(null)),
    ];
  }

  FcAction delete(FileEntry entry, {VoidCallback? onDeleted}) => FcAction(
    label: _context.words.appDelete,
    icon: FcIcon.delete,
    destructive: true,
    section: 1,
    onSelected: () => _delete(entry, onDeleted),
  );

  Future<void> share(FileEntry entry) async {
    if (entry.bytes > AgentFile.mostBytes) return _sayTooLarge(entry.name);
    await attempt(
      _context,
      () => _ref
          .read(outsideProvider)
          .share(files: [AgentFile(_home, _id, entry)], from: _context),
    );
  }

  /// Completes with the new path, or null when nothing has changed.
  Future<String?> rename(FileEntry entry) async {
    final words = _context.words;
    final name = await _askName(
      title: words.agentsFileRename(entry.name),
      confirm: words.appRename,
      initial: entry.name,
    );
    if (name == null || name == entry.name) return null;
    final folder = folderOf(entry.path);
    final path = pathIn(folder, name);
    var isTaken = false;
    final isDone = await _change(() async {
      isTaken = await _isTaken(folder, name, except: entry.path);
      if (!isTaken) await _home.moveFile(_id, entry.path, path);
    });
    if (isTaken) _sayTaken(name);
    return isDone && !isTaken ? path : null;
  }

  Future<void> createFolder(String folder) async {
    final words = _context.words;
    final name = await _askName(
      title: words.agentsFolderNew,
      confirm: words.agentsFolderCreate,
      hint: words.agentsFileName,
    );
    if (name == null) return;
    var isTaken = false;
    await _change(() async {
      isTaken = await _isTaken(folder, name);
      if (!isTaken) await _home.createFolder(_id, pathIn(folder, name));
    });
    if (isTaken) _sayTaken(name);
  }

  /// Copies files of the user to [folder]. Nothing there is replaced.
  Future<void> bring(String folder) async {
    String? tooLarge;
    await _change(() async {
      final chosen = await _ref.read(outsideProvider).pickFiles();
      if (chosen.isEmpty) return;
      final taken = {
        for (final entry in await _home.files(_id, folder)) entry.name,
      };
      for (final file in chosen) {
        final bytes = await _bytesOf(file);
        if (bytes == null) {
          tooLarge = file.name;
          continue;
        }
        final name = freeName(file.name, taken);
        taken.add(name);
        await _home.writeFile(_id, pathIn(folder, name), bytes);
      }
    });
    if (tooLarge case final name?) _sayTooLarge(name);
  }

  /// Null when there are more than [AgentFile.mostBytes].
  static Future<List<int>?> _bytesOf(ChatFile file) async {
    if ((file.size ?? 0) > AgentFile.mostBytes) return null;
    final bytes = BytesBuilder(copy: false);
    await for (final part in file.open()) {
      bytes.add(part);
      if (bytes.length > AgentFile.mostBytes) return null;
    }
    return bytes.takeBytes();
  }

  Future<void> _delete(FileEntry entry, VoidCallback? onDeleted) async {
    final words = _context.words;
    final last = lastingContext(_context);
    final phone = _ref.read(thisPhoneProvider);
    final revisions = _ref.read(agentRevisions);
    String? trashId;
    final isDone = await _change(
      () async => trashId = await _home.deleteFile(_id, entry.path),
    );
    if (!isDone) return;
    onDeleted?.call();
    if (!last.mounted) return;
    offerUndelete(
      last,
      phone,
      trashId: trashId,
      text: words.agentsFileDeleted(entry.name),
      onBack: () => revisions.touch(_id),
    );
  }

  Future<bool> _change(Future<void> Function() action) async {
    final revisions = _ref.read(agentRevisions);
    final isDone = await attempt(_context, action);
    revisions.touch(_id);
    return isDone;
  }

  Future<bool> _isTaken(String folder, String name, {String? except}) async =>
      (await _home.files(
        _id,
        folder,
      )).any((other) => other.name == name && other.path != except);

  void _sayTaken(String name) {
    if (_context.mounted) {
      showFcNotice(_context, _context.words.agentsFileTaken(name));
    }
  }

  void _sayTooLarge(String name) {
    if (!_context.mounted) return;
    final words = _context.words;
    showFcNotice(
      _context,
      words.agentsFileTooLarge(name, words.bytes(AgentFile.mostBytes)),
    );
  }

  /// Null when the user has changed their mind.
  Future<String?> _askName({
    required String title,
    required String confirm,
    String? initial,
    String? hint,
  }) async {
    final words = _context.words;
    var last = initial;
    String? message;
    while (true) {
      final answer = await showFcPrompt(
        _context,
        title: title,
        confirm: confirm,
        initial: last,
        hint: hint,
        message: message,
      );
      final name = answer?.trim();
      if (name == null || name.isEmpty || !_context.mounted) return null;
      if (!name.contains('/') && !name.startsWith('.')) return name;
      // Another place, or hidden from this list. Neither is a name.
      last = name;
      message = words.agentsFileNameWrong;
    }
  }
}

/// "plan.md", or "plan 2.md" when [taken] has that already.
String freeName(String name, Set<String> taken) {
  final plain = name
      .replaceAll('/', '')
      .replaceFirst(RegExp(r'^[.\s]+'), '')
      .trim();
  final wanted = plain.isEmpty ? 'file' : plain;
  if (!taken.contains(wanted)) return wanted;
  final dot = wanted.lastIndexOf('.');
  final (stem, ending) = dot < 1
      ? (wanted, '')
      : (wanted.substring(0, dot), wanted.substring(dot));
  for (var number = 2; ; number++) {
    final name = '$stem $number$ending';
    if (!taken.contains(name)) return name;
  }
}
