import 'package:fc_core/fc_core.dart' show redactSecrets, revealed;

/// What a company, a messenger or a server answered, ready to be shown: without
/// [secrets], which some of them repeat in their errors, with hidden characters
/// made visible, and not longer than somebody would read.
///
/// Null when nothing is left to say.
String? said(String? text, {Iterable<String> secrets = const []}) {
  if (text == null) return null;
  var out = text;
  for (final secret in secrets) {
    final value = secret.trim();
    // Shorter ones would tear holes into ordinary words.
    if (value.length >= 4) out = out.replaceAll(value, '…');
  }
  out = revealed(redactSecrets(out)).trim();
  if (out.isEmpty) return null;
  return out.runes.length <= _longest
      ? out
      : '${String.fromCharCodes(out.runes.take(_longest))}…';
}

const int _longest = 300;
