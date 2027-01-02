import 'package:fc_llm/fc_llm.dart';
import 'package:logging/logging.dart';

import '../attachments/attachment_place.dart';
import '../attachments/file_notes.dart';
import '../store/message_store.dart';
import 'history.dart';
import 'texts.dart';
import 'turn.dart';

final Logger _log = Logger('fc.engine');

/// Finds the PDF, recording or video because of which a provider refuses a
/// request, such as a PDF with a password. Left in, it would make every later
/// message of the chat fail as well. Pictures have rules of their own.
///
/// Nobody can be sure what a refusal is about. So a file is first left out of
/// the next request only, and for good when the provider has answered without
/// it: what fails for another reason costs nobody a file.
final class RefusedFiles {
  RefusedFiles(this._turn);

  final Turn _turn;

  /// The files of messages, by id, as the next request has them.
  final Map<int, List<MediaPart>> onTrial = {};
  bool _hasLeftOutNewest = false;

  /// Leaves out a file of a kind that [message] of the provider names. Returns
  /// whether there was one.
  bool leaveOutNamed(String message) {
    final isAny = _anyFile.hasMatch(message);
    final kinds = {
      for (final MapEntry(key: kind, value: words) in _kinds.entries)
        if (isAny || words.hasMatch(message)) kind,
    };
    return kinds.isNotEmpty && leaveOut(kinds: kinds);
  }

  /// Leaves out the newest file first, because what was sent before it was
  /// accepted, then the others. With [onlyNew] these are only files that no
  /// answer came after. Returns whether there were any, so it ends by itself
  /// when it is asked again and again.
  bool leaveOut({Set<String>? kinds, bool onlyNew = false}) {
    final sent = _sent(kinds);
    final fresh = sent.where((file) => file.isNew);
    final chosen = switch (onlyNew ? fresh : sent) {
      final files when !_hasLeftOutNewest => files.take(1),
      _ when fresh.isNotEmpty => fresh,
      final files => files,
    }.toList();
    if (chosen.isEmpty) return false;
    _hasLeftOutNewest = true;
    for (final (:row, :index, isNew: _) in chosen) {
      final files = [..._filesOf(row)];
      files[index] = files[index].withRefusal(
        refusalNote(files[index], canOpenPdf: _canOpen(row, files[index])),
      );
      onTrial[row.message.id] = files;
    }
    return true;
  }

  /// Like [leaveOut], for a request that is too large. There is no doubt that
  /// it helps, so the files are left out for good. With [onlyNew] not a
  /// recording: it is small, and may be all that the user said.
  bool dropTooLarge({bool onlyNew = false}) {
    final kinds = onlyNew ? const {'pdf', 'video'} : null;
    if (!leaveOut(kinds: kinds, onlyNew: onlyNew)) return false;
    settle();
    _hasLeftOutNewest = true;
    return true;
  }

  /// Nothing was won without the files, so the next request has them again.
  void bringBack() {
    onTrial.clear();
    _hasLeftOutNewest = false;
  }

  /// The provider has answered without the files.
  void settle() {
    _hasLeftOutNewest = false;
    if (onTrial.isEmpty) return;
    _log.info('The provider refused files, so they are left out');
    final store = _turn.kernel.store;
    store.transaction(() => onTrial.forEach(store.messages.setMedia));
    onTrial.clear();
  }

  List<MediaPart> _filesOf(HistoryRow row) =>
      onTrial[row.message.id] ?? row.message.media;

  /// The files of [kinds] that are in the next request, newest first.
  List<({HistoryRow row, int index, bool isNew})> _sent(Set<String>? kinds) {
    final kernel = _turn.kernel;
    final model = kernel.models.info(_turn.models.first);
    final rows = kernel.store.messages.history(_turn.sessionId);
    final lastAnswer = rows.lastIndexWhere(
      (row) =>
          row.message.role == 'assistant' &&
          !DisplayKind.notForModel.contains(row.message.displayKind),
    );
    return [
      for (final (at, row) in rows.indexed.toList().reversed)
        if (row.sendsMedia)
          for (final (index, file) in _filesOf(row).indexed.toList().reversed)
            if (!file.isImage &&
                isSentTo(model, file) &&
                (kinds == null || kinds.contains(file.kind)))
              (row: row, index: index, isNew: at > lastAnswer),
    ];
  }

  /// Whether the agent has the tool, if only behind `tool_search`, and a file
  /// to open: in a group, those of others are not in the workspace.
  bool _canOpen(HistoryRow row, MediaPart file) {
    final names = _turn.frozen.toolNames;
    final hasTool =
        names.contains('pdf') ||
        names.contains('tool_search') &&
            _turn.kernel.toolBox.described(const ['pdf']).isNotEmpty;
    return hasTool &&
        (!describesFiles(row.modelText) ||
            row.modelText.contains(attachmentPlace(file)));
  }

  static RegExp _words(String words) =>
      RegExp('(?<![a-z])(?:$words)(?![a-z])', caseSensitive: false);

  static final Map<String, RegExp> _kinds = {
    'pdf': _words(r'pdfs?|documents?|pages?|passwords?|encrypt\w*'),
    'audio': _words('audio|sound|recordings?'),
    'video': _words('videos?'),
  };

  static final RegExp _anyFile = _words(
    'files?|attachments?|inline_?data|mime_?types?|media',
  );
}
