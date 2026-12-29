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
/// saw [shown]. The key for one server is not for another. Null when a star
/// stands for nothing, or nobody can say for what.
///
/// A star keeps its meaning with the name of its parameter, or its place in the
/// path. Those that were moved mean what is left, in its order.
Uri? withoutStars(Uri typed, {required Uri shown, required String whole}) {
  final hidden = behindStars(shown, whole);
  if (hidden == null || typed.origin != shown.origin) return null;
  final parts = '$typed'.split(_stars);
  final places = _placesIn('$typed');
  final known = _placesIn('$shown');
  final inPath = places.where((place) => place.name == null).length;
  final isPathWhole =
      inPath == known.where((place) => place.name == null).length;
  final free = [for (var i = 0; i < known.length; i++) i];
  final found = [
    for (final place in places)
      switch (free
          .where(
            (i) => place.name == null && isPathWhole
                ? known[i].name == null
                : known[i] == place,
          )
          .firstOrNull) {
        final i? when free.remove(i) => hidden[i],
        _ => null,
      },
  ];
  final left = found.where((value) => value == null).length;
  if (left > 0 && left != free.length) return null;
  final rest = free.iterator;
  final text = StringBuffer(parts.first);
  for (final (index, value) in found.indexed) {
    text
      ..write(value ?? hidden[(rest..moveNext()).current])
      ..write(parts[index + 1]);
  }
  final filled = Uri.tryParse('$text');
  // Stars can also stand for a part of the host.
  return filled != null && filled.origin == Uri.parse(whole).origin
      ? filled
      : null;
}

/// Where the stars in [address] are: in the parameter [name], or after so many
/// [parts] of the path.
List<({String? name, int parts})> _placesIn(String address) => [
  for (final star in _stars.allMatches(address))
    switch (address.substring(0, star.start)) {
      final before when before.contains('?') => (
        name: before.split(RegExp('[?&]')).last.split('=').first,
        parts: 0,
      ),
      final before => (name: null, parts: '/'.allMatches(before).length),
    },
];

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
