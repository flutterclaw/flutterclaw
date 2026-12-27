import '../api/principal.dart';
import '../attachments/attachment_shelf.dart';
import '../attachments/file_notes.dart';
import '../attachments/file_reader.dart';
import 'system_prompt.dart';
import 'turn.dart';

/// Reads the files of new messages, before the model sees them for the first
/// time.
///
/// It is part of the turn, so that the message is in the chat at once and the
/// user can stop while a large file is being read. What was not finished then,
/// or when the process ended, is done by the next turn: until it is, no request
/// has had the message, and afterwards it never changes again.
Future<void> readFiles(Turn turn) async {
  final kernel = turn.kernel;
  final messages = kernel.store.messages;
  final rows = [
    for (final row in messages.history(turn.sessionId))
      if (row.message.role == 'user' &&
          row.message.media.isNotEmpty &&
          row.modelText.contains(pendingFiles))
        row,
  ];
  if (rows.isEmpty) return;
  turn.feed.status('files', kernel.say('Reading the attached files'));
  final session = turn.session;
  // A group never gets to see files of the workspace, and what strangers send
  // there does not belong into it.
  final hasPlaces = turn.by.surface != Surface.group && !isGroupChat(session);
  final workspace = session.workspace ?? turn.agent.workspace;
  final model = turn.models.firstOrNull;
  final window = model == null
      ? 128000
      : kernel.models.info(model).contextWindow;
  for (final row in rows) {
    final files = row.message.media;
    if (hasPlaces) {
      final shelf = AttachmentShelf(kernel);
      for (final file in files) {
        await shelf.place(file, workspace: workspace, cancel: turn.cancel);
      }
    }
    final section = await FileReader(
      contextWindow: window,
      hasPlaces: hasPlaces,
    ).read(files, cancel: turn.cancel);
    turn.cancel.throwIfCancelled();
    messages.setModelText(
      row.message.id,
      row.modelText.replaceFirst(pendingFiles, section),
    );
  }
  turn.feed.clearWaiting();
}
