import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';

import '../../api/principal.dart';
import '../../api/tool.dart';
import '../../attachments/attachment_place.dart';
import '../../attachments/attachment_shelf.dart';
import '../../engine/user_files.dart';
import '../../kernel/kernel.dart';
import '../schema.dart';
import '../text_window.dart';
import '../tool_failure.dart';
import '../tool_traits.dart';

/// `text_to_speech`: has the voice of the phone say something into a sound
/// file. The engine hands the file to the user.
final class TextToSpeechTool extends Tool implements ExplainsAbsence {
  TextToSpeechTool(this._kernel);

  /// A few minutes of speech; more is better read than heard.
  static const int _maxText = 3000;

  final Kernel _kernel;

  @override
  final ToolDescriptor descriptor = ToolDescriptor(
    name: 'text_to_speech',
    description:
        'Turn a text into a sound file spoken by the voice of the phone, for '
        'a voice message or something to listen to later. The user gets the '
        'file, so do not send it again. To say something out loud right now, '
        'use media with speak.',
    parameters: schema(
      {
        'text': text(
          'What is said, in plain sentences. Code and formatting are left out.',
        ),
        'language': text(
          'The language of the text, such as de-DE, when it is not the one '
          'the user speaks.',
        ),
      },
      required: ['text'],
    ),
    toolset: 'media',
    risk: ToolRisk.write,
    timeout: const Duration(minutes: 5),
  );

  @override
  bool isAvailable(Principal principal) => absenceReason == null;

  @override
  String? get absenceReason => _kernel.host.speechSynthesis == null
      ? _kernel.say('Needs a phone that can speak.')
      : null;

  @override
  ToolActionSummary describe(JsonMap arguments, Phrases say) =>
      ToolActionSummary(
        action: arguments.str('text') ?? '',
        explanation: say('Turns a text into a sound file.'),
      );

  @override
  Future<ToolResult> run(JsonMap arguments, ToolContext context) async {
    final words = arguments.requireStr('text').trim();
    if (words.isEmpty) throw const ToolFailure('The text is empty.');
    if (words.length > _maxText) {
      throw const ToolFailure(
        'The text is longer than $_maxText characters. Say the gist of it, or '
        'make several files.',
      );
    }
    final voice = _kernel.host.speechSynthesis;
    if (voice == null) throw ToolFailure(absenceReason ?? 'Not available.');
    final sound = await voice.synthesize(
      words,
      language: arguments.text('language'),
      cancel: context.cancel,
    );
    context.cancel.throwIfCancelled();
    if (sound == null) {
      throw const ToolFailure(
        'The phone could not say this. It may have no voice for the language.',
      );
    }
    final stored = await _kernel.media.import(
      Stream.value(sound),
      name: 'speech-${_nameOf(words)}.m4a',
      mimeType: 'audio/mp4',
    );
    final part = MediaPart(
      mimeType: stored.mimeType,
      blob: stored.blob,
      name: stored.name,
    );
    await AttachmentShelf(_kernel)
        .place(part, workspace: context.workspace, cancel: context.cancel);
    return ToolResult(
      text: switch (filesForProgram(_kernel, context)) {
        final note? => 'Said in ${attachmentPlace(part)}. $note',
        null => 'The user gets to hear it: ${attachmentPlace(part)}',
      },
      media: [part],
      summary: oneLine(words, 80),
    );
  }

  /// The first words of [spoken].
  static String _nameOf(String spoken) {
    final words = RegExp(r'[\p{L}\p{N}]+', unicode: true)
        .allMatches(spoken.toLowerCase())
        .map((match) => match[0]!)
        .take(4)
        .join('-');
    return words.isEmpty ? 'file' : safeHead(words, 40);
  }
}
