import 'package:fc_core/fc_core.dart';

/// [url] as people, agents and logs may see it. Many services give everybody an
/// address with a key in it, for which there are stars.
Uri shownAddress(Uri url) {
  final text = redactSecrets('$url'.replaceAll(_secretParameter, _stars))
      .replaceAll('[redacted]', _stars)
      .replaceAll(_random, _stars);
  return text == '$url' ? url : Uri.parse(text);
}

/// Whether a part of [shown] is not there to be seen.
bool hasStars(Uri shown) => '$shown'.contains(_stars);

/// What the stars in [shown] stand for in the address [whole], in their order.
/// Null when it is another address.
List<String>? behindStars(Uri shown, String whole) {
  final parts = '$shown'.split(_stars).map(RegExp.escape);
  final match = RegExp('^${parts.join('(.+)')}\$').firstMatch(whole);
  return match == null
      ? null
      : [for (var i = 1; i <= match.groupCount; i++) match[i]!];
}

/// [typed] with what its stars stood for in the address [whole], of which people
/// saw [shown]. The key for one server is not for another.
Uri withoutStars(Uri typed, {required Uri shown, required String whole}) {
  final hidden = behindStars(shown, whole);
  final parts = '$typed'.split(_stars);
  if (hidden == null ||
      typed.origin != shown.origin ||
      parts.length != hidden.length + 1) {
    return typed;
  }
  final filled = Uri.tryParse(
    [
      for (final (index, part) in parts.indexed) ...[
        if (index > 0) hidden[index - 1],
        part,
      ],
    ].join(),
  );
  // Stars can also stand for a part of the host.
  return filled != null && filled.origin == Uri.parse(whole).origin
      ? filled
      : typed;
}

const String _stars = '***';

/// The value of a parameter whose name says that it is a secret. `keyword`,
/// `author` and `monkey` only look like it.
final RegExp _secretParameter = RegExp(
  r'(?<=[?&](?:(?:[^=&#]*[_-])?(?:key|auth|sig)|'
  r'[^=&#]*(?:api[_-]?key|token|secret|password|passphrase))=)[^&#]+',
  caseSensitive: false,
);

/// A part of a path or a value that is long and random, as no name is.
final RegExp _random = RegExp(
  r'(?<=[/=])(?=[^/&?#]*\d)(?:(?=[^/&?#]*[a-z])(?=[^/&?#]*[A-Z])[\w%+~.-]{32,}|'
  r'[0-9a-f]{32,})(?=[/&?#]|$)',
);
