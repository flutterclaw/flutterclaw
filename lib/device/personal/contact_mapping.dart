/// Between the contacts of flutter_contacts and those of the contract.
library;

import 'package:fc_phone/fc_phone.dart';
import 'package:flutter_contacts/flutter_contacts.dart' as book;

PhoneContact contactOf(book.Contact contact) {
  final name = contact.name;
  final organization = contact.organizations.firstOrNull;
  final company = _text(organization?.name);
  final phones = [
    for (final phone in contact.phones)
      if (_text(phone.number) != null)
        Labeled(phone.number, _labelName(phone.label)),
  ];
  final emails = [
    for (final email in contact.emails)
      if (_text(email.address) != null)
        Labeled(email.address, _labelName(email.label)),
  ];
  final parts = [
    for (final part in [name?.first, name?.middle, name?.last]) ?_text(part),
  ].join(' ');
  return PhoneContact(
    id: contact.id ?? '',
    name:
        _text(contact.displayName) ??
        _text(parts) ??
        company ??
        phones.firstOrNull?.value ??
        emails.firstOrNull?.value ??
        '',
    givenName: name?.first ?? '',
    familyName: name?.last ?? '',
    company: company,
    jobTitle: _text(organization?.jobTitle),
    phones: phones,
    emails: emails,
    addresses: [
      for (final address in contact.addresses)
        if (_text(addressText(address)) != null)
          Labeled(addressText(address), _labelName(address.label)),
    ],
    birthday: birthdayText(contact.events),
    notes: _text(contact.notes.firstOrNull?.note),
  );
}

String addressText(book.Address address) =>
    _text(address.formatted) ??
    [
      for (final part in [
        address.street,
        address.city,
        address.state,
        address.postalCode,
        address.country,
      ])
        ?_text(part),
    ].join(', ');

String? birthdayText(List<book.Event> events) {
  for (final event in events) {
    if (event.label.label != book.EventLabel.birthday) continue;
    String two(int value) => value.toString().padLeft(2, '0');
    final year = event.year;
    final day = '${two(event.month)}-${two(event.day)}';
    return year == null ? '--$day' : '${year.toString().padLeft(4, '0')}-$day';
  }
  return null;
}

final _birthday = RegExp(r'^(\d{4}|-)-(\d{2})-(\d{2})$');

/// Reads `YYYY-MM-DD` or `--MM-DD`.
book.Event parseBirthday(String text) {
  final match = _birthday.firstMatch(text.trim());
  if (match != null) {
    final year = int.tryParse(match[1]!);
    final month = int.parse(match[2]!);
    final day = int.parse(match[3]!);
    // A leap year, so that 29 February without a year passes.
    final date = DateTime.utc(year ?? 2000, month, day);
    if (date.month == month && date.day == day) {
      return book.Event(
        year: year,
        month: month,
        day: day,
        label: const book.Label(book.EventLabel.birthday),
      );
    }
  }
  throw const PhoneFailed(
    'A birthday is written as YYYY-MM-DD, or --MM-DD without the year.',
  );
}

/// The numbers to write. One that is already there stays the object it is, with
/// all that the contract does not carry.
List<book.Phone> phonesOf(List<Labeled> wanted, List<book.Phone> present) => [
  for (final entry in _nonEmpty(wanted))
    present
            .where(
              (old) =>
                  old.number == entry.value &&
                  _labelName(old.label) == entry.label,
            )
            .firstOrNull ??
        book.Phone(
          number: entry.value,
          label: _label(
            entry.label,
            book.PhoneLabel.values,
            book.PhoneLabel.mobile,
            book.PhoneLabel.custom,
          ),
        ),
];

List<book.Email> emailsOf(List<Labeled> wanted, List<book.Email> present) => [
  for (final entry in _nonEmpty(wanted))
    present
            .where(
              (old) =>
                  old.address == entry.value &&
                  _labelName(old.label) == entry.label,
            )
            .firstOrNull ??
        book.Email(
          address: entry.value,
          label: _label(
            entry.label,
            book.EmailLabel.values,
            book.EmailLabel.home,
            book.EmailLabel.custom,
          ),
        ),
];

/// An address is one line in the contract. A new one goes into the street,
/// which is what both systems show.
List<book.Address> addressesOf(
  List<Labeled> wanted,
  List<book.Address> present,
) => [
  for (final entry in _nonEmpty(wanted))
    present
            .where(
              (old) =>
                  addressText(old) == entry.value &&
                  _labelName(old.label) == entry.label,
            )
            .firstOrNull ??
        book.Address(
          formatted: entry.value,
          street: entry.value,
          label: _label(
            entry.label,
            book.AddressLabel.values,
            book.AddressLabel.home,
            book.AddressLabel.custom,
          ),
        ),
];

Iterable<Labeled> _nonEmpty(List<Labeled> entries) =>
    entries.where((entry) => entry.value.trim().isNotEmpty);

String? _labelName<T extends Enum>(book.Label<T> label) =>
    label.label.name == 'custom' ? _text(label.customLabel) : label.label.name;

book.Label<T> _label<T extends Enum>(
  String? name,
  List<T> known,
  T usual,
  T custom,
) {
  final asked = name?.trim();
  if (asked == null || asked.isEmpty) return book.Label(usual);
  for (final label in known) {
    if (label != custom && label.name.toLowerCase() == asked.toLowerCase()) {
      return book.Label(label);
    }
  }
  return book.Label(custom, asked);
}

String? _text(String? value) =>
    value == null || value.trim().isEmpty ? null : value;
