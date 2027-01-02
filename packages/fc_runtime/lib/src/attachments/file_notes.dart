import 'package:fc_llm/fc_llm.dart';

import '../tools/files/workspace_files.dart' show formatBytes;
import '../tools/pipeline/untrusted.dart';
import '../tools/text_window.dart';
import 'attachment_place.dart';

const String _opening = '[Files of this message, added by the app]';
const String _closing = '[End of the files]';

/// The part of a message that tells the model about the files that came with
/// it. It is stored with the message, so later requests repeat it unchanged.
String filesSection(Iterable<String> notes) =>
    [_opening, ...notes, _closing].join('\n');

/// Stands for the section until the files were read, which happens before the
/// message is sent to a model for the first time.
final String pendingFiles = filesSection(const ['They were not read yet.']);

/// Whether the model learns from [modelText] which files came with it.
bool describesFiles(String modelText) => modelText.contains(_opening);

/// The section in [modelText], or an empty text.
String filesSectionIn(String modelText) {
  final start = modelText.indexOf(_opening);
  final end = start < 0 ? -1 : modelText.indexOf(_closing, start);
  return end < 0 ? '' : modelText.substring(start, end + _closing.length);
}

/// First line about a file. With [hasPlace] the agent can open it.
String fileLine(MediaPart file, {required bool hasPlace}) =>
    '"${shownNameOf(file)}" (${file.mimeType}, '
    '${formatBytes(file.blob.bytes)})'
    '${hasPlace ? ', in the workspace as ${attachmentPlace(file)}' : ''}.';

/// What a file says, as text of others: who sends a file did not have to write
/// it.
String fileContent(MediaPart file, String text) => wrapUntrusted(
  text.replaceAll(_opening, '(Files of this message)').replaceAll(_closing, ''),
  source: shownNameOf(file),
);

/// A name somebody else chose, made harmless enough to stand in quotes.
String shownNameOf(MediaPart file) {
  final name = file.name?.trim() ?? '';
  if (name.isEmpty) return 'file';
  return oneLine(
    neutralizeMarkers(name.replaceAll(RegExp(r'["\[\]<>]'), '')),
    100,
  );
}

/// What the model reads in place of a file it cannot take, or that is not sent
/// any more.
String unseenNote(MediaPart file) {
  if (file.refusal case final note?) return note;
  final name = '"${shownNameOf(file)}"';
  if (file.isPdf) {
    return '[$name is not shown to you, because this model does not read PDF '
        'files by itself. Open it with the tool `pdf`.]';
  }
  if (file.isImage) {
    return '[You cannot see $name in this message. Look at it with the tool '
        '`vision_analyze`.]';
  }
  return file.isAudio
      ? '[You cannot hear $name in this message.]'
      : '[You cannot see $name in this message.]';
}

/// What the model reads from now on in place of a file its provider refused.
/// With [canOpenPdf] the agent has a tool that reads it.
String refusalNote(MediaPart file, {required bool canOpenPdf}) {
  final name = '"${shownNameOf(file)}"';
  if (!file.isPdf) {
    return '[You cannot ${file.isAudio ? 'hear' : 'see'} $name in this '
        'message, because the AI provider refused it.]';
  }
  const why =
      'because the AI provider refused it. It may be protected with a '
      'password, damaged or too long.';
  return canOpenPdf
      ? '[$name is not shown to you, $why Open it with the tool `pdf`, and ask '
            'the user for the password if it needs one.]'
      : '[$name is not shown to you, $why Tell the user that you could not '
            'read it.]';
}

/// What the model reads in place of a picture in a format it does not know, of
/// which the phone could make no copy. Nothing the agent has would show it.
String unreadableNote(MediaPart file) =>
    '[You cannot see "${shownNameOf(file)}": you do not read its format, '
    '${file.mimeType}, and it could not be converted here. Tell the user, and '
    'ask for it as a JPEG or as a screenshot.]';

/// What the model reads from now on in place of a picture that was too large
/// for the provider, [byItself] or together with the others.
String tooLargeNote(MediaPart file, {required bool byItself}) {
  final name = '"${shownNameOf(file)}"';
  return byItself
      ? '[You cannot see $name in this message, because it is too large for the '
            'AI provider. Tell the user, and ask for a smaller one, such as a '
            'screenshot.]'
      : '[You cannot see $name in this message any more, because the pictures '
            'of this conversation were too large together. Look at it with the '
            'tool `vision_analyze`.]';
}

/// Like [unseenNote], for a file that nothing else in the conversation tells
/// about: one a tool returned, or one of an imported conversation.
String standaloneNote(MediaPart file) => [
  '[A file: ${fileLine(file, hasPlace: true)}]',
  if (isSentAsMedia(file)) unseenNote(file),
].join('\n');

/// Whether [file] is of a kind some models take as it is. The text of all others
/// is in the message, or a tool reads it.
bool isSentAsMedia(MediaPart file) =>
    file.isPdf ||
    file.isImage && file.mimeType != 'image/svg+xml' ||
    file.isAudio ||
    file.mimeType.startsWith('video/');
