import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart' show MediaPart;
import 'package:fc_runtime/fc_runtime.dart';
import 'package:meta/meta.dart';

import '../adapter/channel_event.dart';
import 'chat_origin.dart';
import 'file_intake.dart';

/// What the model hears about the files of the message that is answered. Each
/// one is named, so that a question about it never looks like one without a
/// file.
@immutable
final class QuotedFileNotes {
  const QuotedFileNotes({
    this.attached = const [],
    this.present = const [],
    this.missing = const [],
  });

  final List<String> attached;

  /// Those the conversation has from before.
  final List<String> present;

  /// With the reason.
  final List<String> missing;
}

/// The notes are kept by the id of the message that is answered.
typedef FetchedQuotes = ({
  List<Attachment> attachments,
  Map<String, QuotedFileNotes> notes,
});

typedef _FetchedQuote = ({List<Attachment> attachments, QuotedFileNotes notes});

/// Gets the files of a message that somebody replies to, because "What is
/// this?" is a question about them.
final class QuotedFiles {
  const QuotedFiles(this._runtime, this._files, {required this._channel});

  /// How far back the conversation is searched for them.
  static const int _maxMessages = 100;

  final ClawRuntime _runtime;
  final FileIntake _files;
  final String _channel;

  /// The files of what [messages], which become one prompt, answer in the
  /// conversation with the agent [agentId]. Call it only when their sender was
  /// accepted. Throws a [CancelledException] when [cancel] fires.
  Future<FetchedQuotes> fetch(
    List<MessageReceived> messages, {
    required String agentId,
    required CancelToken cancel,
    required WorthData worthData,
  }) async {
    final attachments = <Attachment>[];
    final notes = <String, QuotedFileNotes>{};
    for (final MessageReceived(:quoted) in messages) {
      if (quoted == null ||
          quoted.files.isEmpty ||
          notes.containsKey(quoted.id)) {
        continue;
      }
      final fetched = await _fetch(
        quoted,
        messages: messages,
        agentId: agentId,
        cancel: cancel,
        worthData: worthData,
      );
      attachments.addAll(fetched.attachments);
      notes[quoted.id] = fetched.notes;
    }
    return (attachments: attachments, notes: notes);
  }

  Future<_FetchedQuote> _fetch(
    QuotedMessage quoted, {
    required List<MessageReceived> messages,
    required String agentId,
    required CancelToken cancel,
    required WorthData worthData,
  }) async {
    final present =
        messages.any(
          (message) =>
              message.messageId == quoted.id && message.files.isNotEmpty,
        )
        ? [for (final file in quoted.files) describeFile(file)]
        : _known(quoted, messages.last.chat, agentId);
    if (present != null) {
      return (
        attachments: const <Attachment>[],
        notes: QuotedFileNotes(present: present),
      );
    }
    final attachments = <Attachment>[];
    final attached = <String>[];
    final missing = <String>[];
    for (final file in quoted.files) {
      if (quoted.isOurs && file.isVoiceNote) {
        // It only reads out what the agent wrote.
        missing.add('${describeFile(file)}: your own words, read aloud');
        continue;
      }
      try {
        final fetched = await _files.fetch(
          [file],
          cancel: cancel,
          worthData: worthData,
          areByAuthor: false,
        );
        attachments.addAll(fetched.attachments);
        missing.addAll(fetched.missing);
        if (fetched.attachments.isNotEmpty) attached.add(describeFile(file));
      } on RuntimeRefusal {
        // The question itself needs no space for this file, so it goes on.
        missing.add('${describeFile(file)}: there is no space for it');
      }
    }
    return (
      attachments: attachments,
      notes: QuotedFileNotes(attached: attached, missing: missing),
    );
  }

  /// Names the files of [quoted] when the model still has the message they came
  /// with and can tell which ones are meant.
  List<String>? _known(QuotedMessage quoted, ChatRef chat, String agentId) {
    final sessions = _runtime.sessions;
    final session = sessions.findByKey(sessionKeyOf(agentId, _channel, chat));
    if (session == null) return null;
    final rows = sessions
        .messages(
          session.id,
          const MessageQuery(
            limit: _maxMessages,
            roles: {'user'},
            includeCompacted: false,
          ),
        )
        .messages;
    final row = rows
        .where((message) => message.externalId == quoted.id)
        .firstOrNull;
    if (row == null) return null;
    final isGroup = chat.kind == ChatKind.group;
    final names = <String>[];
    for (final file in quoted.files) {
      final part = row.media.where((part) => _isSame(part, file)).firstOrNull;
      if (part == null) return null;
      if (!isGroup) {
        names.add(
          '${describeFile(file)}, in the workspace as ${attachmentPlace(part)}',
        );
        continue;
      }
      // The model knows no places in a group, and most pictures have the same
      // name.
      final isOnly =
          rows
              .expand((message) => message.media)
              .where((other) => other.name == part.name)
              .length ==
          1;
      if (!isOnly) return null;
      names.add(describeFile(file));
    }
    return names;
  }

  /// A message that was put together of several, or that answered another one
  /// itself, has more files than its own.
  static bool _isSame(MediaPart part, IncomingFile file) =>
      part.name == file.name &&
      part.mimeType == file.mimeType &&
      part.blob.bytes == file.bytes;
}
