/// Translations that are older than their English text. A translation has the
/// same key as before when the English text changes, so nothing else would tell.
///
/// They are listed in `lib/words/old.json`, by language, until they have been
/// translated again. If a translation is still right, take it out of the list.
library;

import 'dart:convert';
import 'dart:io';

/// The texts of one language by their key.
typedef Texts = Map<String, Object?>;

/// The old translations of each language.
typedef OldTexts = Map<String, List<String>>;

/// The keys in [translation] that need another look: their English text has
/// changed and they have not, now or when they were put into [before].
List<String> oldTexts({
  required Texts english,
  required Texts englishBefore,
  required Texts translation,
  required Texts translationBefore,
  required Iterable<String> before,
}) {
  bool isOld(String key) =>
      english.containsKey(key) &&
      translation[key] == translationBefore[key] &&
      (before.contains(key) || english[key] != englishBefore[key]);
  return [
    for (final key in translation.keys)
      if (key[0] != '@' && isOld(key)) key,
  ]..sort();
}

/// What [file] lists.
OldTexts readOldTexts(File file) {
  if (!file.existsSync()) return const {};
  final json = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
  return {
    for (final MapEntry(:key, :value) in json.entries)
      key: (value! as List<Object?>).cast(),
  };
}

/// Writes [texts] to [file], which is only there when something is old.
void writeOldTexts(File file, OldTexts texts) {
  final old = {
    for (final MapEntry(:key, :value) in texts.entries)
      if (value.isNotEmpty) key: value,
  };
  if (old.isNotEmpty) {
    file.writeAsStringSync(
      '${const JsonEncoder.withIndent('  ').convert(old)}\n',
    );
  } else if (file.existsSync()) {
    file.deleteSync();
  }
}
