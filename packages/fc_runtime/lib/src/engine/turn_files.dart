import '../api/principal.dart';
import '../attachments/attachment_shelf.dart';
import '../attachments/file_notes.dart';
import '../attachments/file_reader.dart';
import '../tools/pipeline/untrusted.dart';
import '../tools/text_window.dart';
import 'system_prompt.dart';
import 'texts.dart';
import 'turn.dart';
import 'turn_sound.dart';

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
  final history = messages.history(turn.sessionId);
  final rows = [
    for (final row in history)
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
  var wasTold = history.any((row) => row.modelText.contains(howToHear));
  for (final row in rows) {
    final id = row.message.id;
    final sound = TurnSound(turn);
    final files = await sound.read(
      row.message.media,
      onHeard: (files) => messages.setMedia(id, files),
    );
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
    final needsHint = sound.lacksHelp && !wasTold;
    wasTold |= needsHint;
    final spoken = [
      for (final file in files)
        if (file.isVoiceNote)
          if (safeHead(file.transcript?.trim() ?? '', _maxSpoken)
              case final words
              when words.isNotEmpty &&
                  // A message that is asked again has them already.
                  !row.message.text.contains(words))
            words,
    ].join('\n\n');
    kernel.store.transaction(() {
      messages.setModelText(
        id,
        _joined(
          row.modelText.replaceFirst(
            pendingFiles,
            needsHint ? '$section\n$howToHear' : section,
          ),
          // Whoever writes in a group is no more trusted than what they say.
          hasPlaces ? spoken : neutralizeMarkers(defangMarkers(spoken)),
        ),
      );
      if (spoken.isNotEmpty) messages.addSpoken(id, spoken);
    });
  }
  turn.feed.clearWaiting();
}

/// Characters of a voice note that are read as the message, about two hours of
/// speech.
const int _maxSpoken = 100000;

/// Said to the agent once in a chat.
const String howToHear =
    '[System note: Nothing is set up that can write down recordings, so you '
    'cannot hear this one. Tell the user so, and in one sentence what helps: '
    'an account in the AI providers of the app that can, such as OpenAI, Groq, '
    'Mistral or Google Gemini.]';

/// [modelText] ends with what the author typed, or with their name in a group.
String _joined(String modelText, String spoken) => spoken.isEmpty
    ? modelText
    : modelText.endsWith('] ')
    ? '$modelText$spoken'
    : '$modelText\n\n$spoken';
