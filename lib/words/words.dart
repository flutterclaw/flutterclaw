/// Everything the app says, in the language of the user.
///
/// Texts live in `parts/<feature>.arb`; run `dart run tool/words.dart` after
/// changing them.
library;

import 'package:flutter/widgets.dart';

import 'generated/words.dart';

export 'generated/words.dart';
export 'languages.dart';
export 'lists.dart';
export 'measures.dart';
export 'revealed_words.dart';
export 'trouble_words.dart';
export 'when.dart';

extension WordsOf on BuildContext {
  Words get words => Words.of(this);
}
