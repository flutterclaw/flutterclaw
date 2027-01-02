import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart';

/// Lines for the files of an answer, which a client gets as text: it has to
/// learn that there is something it does not see. Empty without [files].
String fileLines(ClawRuntime runtime, List<MediaPart> files) => [
  for (final file in files)
    runtime.say(
      '{name} ({size}) stays on the phone, in the chat with this answer.',
      {'name': _nameOf(file), 'size': formatBytes(file.blob.bytes)},
    ),
].join('\n\n');

/// [text] and below it [files], what an answer says about its files.
String withFiles(String text, String files) =>
    [text, files].where((part) => part.isNotEmpty).join('\n\n');

/// The name can come from a stranger, and programs show an answer as Markdown.
String _nameOf(MediaPart file) {
  final name = (file.name ?? '')
      .split(RegExp(r'[/\\]'))
      .last
      .replaceAll(RegExp(r'[\s\[\]<>`*!]+'), ' ')
      .trim();
  if (name.isEmpty) return attachmentPlace(file).split('/').last;
  final letters = name.runes;
  return letters.length <= 80
      ? name
      : '…${String.fromCharCodes(letters.skip(letters.length - 80))}';
}
