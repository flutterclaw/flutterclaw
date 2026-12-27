/// Which contacts a text finds, and which come first.
library;

import 'package:fc_phone/fc_phone.dart';

const _accents = {
  'a': 'àáâãäåāăą',
  'c': 'çćĉċč',
  'd': 'ďđ',
  'e': 'èéêëēĕėęě',
  'g': 'ĝğġģ',
  'i': 'ìíîïĩīĭįı',
  'l': 'ĺļľŀł',
  'n': 'ñńņňŉ',
  'o': 'òóôõöøōŏő',
  'r': 'ŕŗř',
  's': 'śŝşšș',
  't': 'ţťŧț',
  'u': 'ùúûüũūŭůűų',
  'y': 'ýÿŷ',
  'z': 'źżž',
};

final _plain = <int, int>{
  for (final MapEntry(:key, :value) in _accents.entries)
    for (final accented in value.runes) accented: key.codeUnitAt(0),
};

/// Small letters without the accents of European languages.
String foldText(String text) => String.fromCharCodes([
  for (final rune in text.toLowerCase().runes) _plain[rune] ?? rune,
]);

final _notDigit = RegExp(r'[^0-9]');
final _numberLike = RegExp(r'^[0-9\s+\-().·/]+$');

/// Whether [number] is what [query] asks for, however either is written. A
/// query with a country code finds a number stored without one, and a query
/// with the 0 of long distance calls one stored with a country code.
bool numberMatches(String query, String number) {
  if (!_numberLike.hasMatch(query.trim())) return false;
  final asked = query.replaceAll(_notDigit, '');
  if (asked.length < 3) return false;
  final stored = number.replaceAll(_notDigit, '');
  final core = asked.replaceFirst(RegExp(r'^0+'), '');
  if (core.length >= 3 && stored.contains(core)) return true;
  final local = stored.replaceFirst(RegExp(r'^0+'), '');
  return local.length >= 7 && asked.endsWith(local);
}

/// How well [contact] answers [text], which is folded. Lower is better, and
/// null is not at all.
int? matchRank(String text, PhoneContact contact) {
  final name = foldText(contact.name);
  if (name.startsWith(text)) return 0;
  final words = name.split(RegExp(r'\s+'));
  if (words.any((word) => word.startsWith(text))) return 1;
  final asked = text.split(RegExp(r'\s+'));
  if (name.contains(text) || asked.every(name.contains)) return 2;
  if (foldText(contact.company ?? '').contains(text)) return 3;
  if (contact.phones.any((phone) => numberMatches(text, phone.value)) ||
      contact.emails.any((email) => foldText(email.value).contains(text))) {
    return 4;
  }
  if (contact.addresses.any(
    (address) => foldText(address.value).contains(text),
  )) {
    return 5;
  }
  return null;
}

int byName(PhoneContact a, PhoneContact b) =>
    foldText(a.name).compareTo(foldText(b.name));

/// The best of [contacts] for [text], at most [limit].
List<PhoneContact> searchContacts(
  Iterable<PhoneContact> contacts,
  String text, {
  required int limit,
}) {
  final asked = foldText(text.trim());
  final found = <(int, PhoneContact)>[];
  for (final contact in contacts) {
    final rank = asked.isEmpty ? 0 : matchRank(asked, contact);
    if (rank != null) found.add((rank, contact));
  }
  found.sort((a, b) {
    final byRank = a.$1.compareTo(b.$1);
    return byRank != 0 ? byRank : byName(a.$2, b.$2);
  });
  return [for (final (_, contact) in found.take(limit)) contact];
}
