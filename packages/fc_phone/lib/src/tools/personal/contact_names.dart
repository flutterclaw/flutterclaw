import 'package:collection/collection.dart';

import '../../phone/ability.dart';
import '../../phone/personal.dart';
import '../phone_tool.dart';
import '../support/output.dart';

/// [addresses], which are phone numbers or e-mail addresses, each with the name
/// it has in the address book: `+49 30 1234567 (Vera)`.
///
/// The number comes first, because it is what counts, and a long name must not
/// push it out of sight.
Future<List<String>> withNames(
  ToolRequest request,
  List<String> addresses,
) async {
  final looked = addresses.take(_mostLookedUp).toList();
  final names = await Future.wait([
    for (final address in looked) _nameOf(request, address),
  ]);
  return [
    for (final (index, address) in addresses.indexed)
      switch (names.elementAtOrNull(index)) {
        null => oneLineOf(address, 320),
        final name => '${oneLineOf(address, 320)} ($name)',
      },
  ];
}

const int _mostLookedUp = 5;

Future<String?> _nameOf(ToolRequest request, String address) async {
  final found = await request.find(
    PhoneAbility.contacts,
    () => request.phone.contacts.search(address, limit: 5),
  );
  final names = {
    for (final contact in found ?? const <PhoneContact>[])
      if (_has(contact, address)) contact.name,
  };
  // Two people can share a number, and naming one of them would be a guess.
  final name = names.singleOrNull;
  return name == null || name.trim().isEmpty ? null : oneLineOf(name, 80);
}

bool _has(PhoneContact contact, String address) => address.contains('@')
    ? contact.emails.any(
        (email) => email.value.trim().toLowerCase() == address.toLowerCase(),
      )
    : contact.phones.any((phone) => isSameNumber(phone.value, address));

/// Whether both are the same line. `030 1234567` can be `+49 30 1234567`, but
/// numbers of two countries that only end alike are not the same.
bool isSameNumber(String a, String b) {
  final (first, second) = (_plain(a), _plain(b));
  if (first == second) return first.length > 1;
  final isWorldwide = first.startsWith('+');
  if (isWorldwide == second.startsWith('+')) return false;
  final (world, local) = isWorldwide ? (first, second) : (second, first);
  final core = local.replaceFirst(RegExp('^0+'), '');
  return core.length >= 7 && world.endsWith(core);
}

/// Digits, with a `+` in front of a number that works everywhere.
String _plain(String number) {
  final digits = number.replaceAll(RegExp('[^0-9]'), '');
  if (number.trimLeft().startsWith('+')) return '+$digits';
  return digits.startsWith('00') ? '+${digits.substring(2)}' : digits;
}

/// [address] so that every way to write it is the same, for a permission that
/// lasts.
String plainAddress(String address) =>
    address.contains('@') ? address.toLowerCase() : _plain(address);
