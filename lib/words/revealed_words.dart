import 'package:fc_core/fc_core.dart' as core show Phrases, revealed;

import 'generated/words.dart';

extension RevealedWords on Words {
  /// [text] of somebody else with everything in it visible, for a reader of this
  /// language. Use it before anything that was not written here is shown to be
  /// decided about.
  String revealed(String text, {bool keepsGaps = false}) => core.revealed(
    text,
    keepsGaps: keepsGaps,
    say: core.Phrases(
      language: localeName.replaceAll('_', '-'),
      translations: {
        '{count} empty lines': measureEmptyLines('{count}'),
        '{count} spaces': measureSpaces('{count}'),
      },
    ),
  );
}
