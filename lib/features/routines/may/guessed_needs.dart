import '../../../app/look/toolsets.dart';
import '../../../local/this_phone.dart' show AgentTools;
import '../../../words/words.dart';

/// What a task probably needs, by the words in it. Only a guess: it decides what
/// the user is asked about, and never what is allowed.
extension GuessedNeeds on Words {
  /// The tools of the phone that [task] speaks of.
  Set<String> needsOf(String task) => {
    for (final (tool, signs) in [
      ('calendar', routinesSignsCalendar),
      ('reminders', routinesSignsReminders),
      ('contacts', routinesSignsContacts),
      ('location', routinesSignsLocation),
      ('health', routinesSignsHealth),
      ('activity', routinesSignsSteps),
      ('camera', routinesSignsPhotos),
      ('notifications', routinesSignsNotifications),
      ('email', routinesSignsMail),
      ('send_message', routinesSignsMessages),
    ])
      if (speaksOf(task, signs)) tool,
  };

  /// The sets of tools whose services [task] calls by their names.
  Set<String> servicesIn(String task, AgentTools tools) => {
    for (final set in {for (final tool in tools.tools) tool.descriptor.toolset})
      if (serviceOfToolset(set) != null && speaksOf(task, toolset(set))) set,
  };
}

/// Whether one of [signs] stands in [text]: words or groups of words with commas
/// between them. They count as whole words, and a `*` at either end stands for
/// whatever a language adds there, or for the next word where nothing is between
/// two of them.
bool speaksOf(String text, String signs) => signs
    .split(RegExp('[,،，、]'))
    .map((sign) => sign.trim())
    .any((sign) => _stands(sign, text));

bool _stands(String sign, String text) {
  final word = sign.replaceAll('*', '').trim();
  if (word.isEmpty) return false;
  const letter = r'[\p{L}\p{M}\p{N}]';
  final pattern = [
    if (!sign.startsWith('*')) '(?<!$letter)',
    word.split(RegExp(r'\s+')).map(RegExp.escape).join(r'\s+'),
    if (!sign.endsWith('*')) '(?!$letter)',
  ].join();
  return RegExp(pattern, caseSensitive: false, unicode: true).hasMatch(text);
}
