/// The arguments of a request make no sense, or name something that does not
/// exist. The [message] is for a model.
final class LendingFailure implements Exception {
  const LendingFailure(this.message);

  final String message;

  @override
  String toString() => message;
}

/// [text], if it is not longer than [max] characters.
String limitedText(String text, String name, int max) {
  if (text.length <= max) return text;
  throw LendingFailure('"$name" may have at most $max characters.');
}

/// The first [max] characters of [text], for what a stranger may have filled
/// without end.
String shortened(String text, int max) {
  if (text.length <= max) return text;
  final isInside = text.codeUnitAt(max - 1) & 0xFC00 == 0xDC00;
  return '${text.substring(0, isInside ? max - 2 : max - 1)}…';
}

/// Checks that a change goes where the card said, [shown], although lists were
/// changed since. Null when the card could not say it.
void checkShown(String? shown, String now) {
  if (shown == null || shown == now) return;
  throw const LendingFailure(
    'What the user agreed to has changed in the meantime. Look again and ask '
    'again.',
  );
}

/// The parts that are there, one below the other, for the card.
String? cardLines(List<String?> parts) {
  final present = [
    for (final part in parts)
      if (part != null && part.trim().isNotEmpty) part.trim(),
  ];
  return present.isEmpty ? null : present.join('\n');
}
