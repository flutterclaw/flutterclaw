import 'package:meta/meta.dart';

import 'encoded_words.dart';

/// Somebody who gets or sends mail.
@immutable
final class MailAddress {
  const MailAddress(this.address, [this.name = '']);

  final String address;

  /// What they call themselves, which proves nothing.
  final String name;

  /// The form for comparing: servers do not tell capitals apart in practice.
  String get key => address.trim().toLowerCase();

  /// Reads one address as a person writes it: `ana@example.com` or
  /// `Ana <ana@example.com>`. Null when it is not exactly one that mail servers
  /// take.
  static MailAddress? tryParse(String text) {
    final list = parseAddresses(text);
    if (list.length != 1) return null;
    final only = list.single;
    return isUsable(only.address) ? only : null;
  }

  /// Whether [address] can stand in a command to a server. Letters outside of
  /// ASCII need a service that hardly any server has.
  static bool isUsable(String address) =>
      address.length <= 254 && _usable.hasMatch(address);

  static final RegExp _usable = RegExp(
    r"^[A-Za-z0-9!#$%&'*+/=?^_`{|}~-]+(?:\.[A-Za-z0-9!#$%&'*+/=?^_`{|}~-]+)*"
    r'@(?:[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z0-9-]{2,63}$',
  );

  @override
  bool operator ==(Object other) =>
      other is MailAddress && other.address == address && other.name == name;

  @override
  int get hashCode => Object.hash(address, name);

  @override
  String toString() => name.isEmpty ? address : '$name <$address>';
}

/// Reads the addresses of a header such as `To`: names with and without
/// quotation marks, comments, and groups, whose names are left out.
List<MailAddress> parseAddresses(String header) {
  final found = <MailAddress>[];
  final name = StringBuffer();
  final comment = StringBuffer();
  String? bracketed;

  void finish() {
    final words = name.toString().trim();
    final address = (bracketed ?? words).replaceAll(RegExp(r'\s'), '');
    if (address.isNotEmpty && found.length < _maxAddresses) {
      final said = bracketed == null ? comment.toString() : words;
      found.add(MailAddress(address, decodeWords(said).trim()));
    }
    name.clear();
    comment.clear();
    bracketed = null;
  }

  for (var i = 0; i < header.length; i++) {
    final char = header[i];
    switch (char) {
      case '"':
        for (i++; i < header.length && header[i] != '"'; i++) {
          if (header[i] == r'\' && i + 1 < header.length) i++;
          name.write(header[i]);
        }
      case '(':
        var depth = 1;
        for (i++; i < header.length && depth > 0; i++) {
          if (header[i] == '(') depth++;
          if (header[i] == ')' && --depth == 0) break;
          comment.write(header[i]);
        }
      case '<':
        final end = header.indexOf('>', i);
        bracketed = header.substring(i + 1, end < 0 ? header.length : end);
        i = end < 0 ? header.length : end;
      case ':' when bracketed == null && !name.toString().contains('@'):
        // The name of a group, which ends with a semicolon.
        name.clear();
      case ',' || ';':
        finish();
      default:
        name.write(char);
    }
  }
  finish();
  return found;
}

const int _maxAddresses = 1000;
