import '../phone/ability.dart';
import '../phone/personal.dart';
import '../phone/phone_error.dart';
import 'fake_control.dart';

/// An address book in memory.
final class FakeContacts implements AddressBook {
  FakeContacts(this._control);

  final FakeControl _control;
  final List<PhoneContact> all = [];

  PhoneContact add(
    String givenName, {
    String familyName = '',
    String? company,
    String? jobTitle,
    List<Labeled> phones = const [],
    List<Labeled> emails = const [],
    List<Labeled> addresses = const [],
    String? birthday,
    String? notes,
  }) {
    final contact = PhoneContact(
      id: _control.nextId('contact'),
      name: _name(givenName, familyName, company),
      givenName: givenName,
      familyName: familyName,
      company: company,
      jobTitle: jobTitle,
      phones: phones,
      emails: emails,
      addresses: addresses,
      birthday: birthday,
      notes: notes,
    );
    all.add(contact);
    return contact;
  }

  @override
  Future<List<PhoneContact>> search(String text, {int limit = 10}) async {
    await _control.enter(
      'contacts.search',
      arguments: {'text': text, 'limit': limit},
      of: PhoneAbility.contacts,
    );
    final wanted = text.toLowerCase();
    // The 0 of long distance calls is not in a number with a country code.
    final digits = _digits(text).replaceFirst(RegExp('^0+'), '');
    bool has(String? value) => value?.toLowerCase().contains(wanted) ?? false;
    final found = [
      for (final contact in all)
        if (has(contact.name) ||
            has(contact.company) ||
            contact.emails.any((e) => has(e.value)) ||
            contact.addresses.any((a) => has(a.value)) ||
            (digits.length >= 3 &&
                contact.phones.any((p) => _digits(p.value).contains(digits))))
          contact,
    ];
    int rank(PhoneContact c) => c.name.toLowerCase().startsWith(wanted) ? 0 : 1;
    found.sort((a, b) {
      final first = wanted.isEmpty ? 0 : rank(a) - rank(b);
      return first != 0 ? first : a.name.compareTo(b.name);
    });
    return found.take(limit).toList();
  }

  @override
  Future<PhoneContact?> read(String id) async {
    await _control.enter(
      'contacts.read',
      arguments: {'id': id},
      of: PhoneAbility.contacts,
    );
    return all.where((contact) => contact.id == id).firstOrNull;
  }

  @override
  Future<PhoneContact> create(ContactDraft draft) async {
    await _control.enter('contacts.create', of: PhoneAbility.contacts);
    return add(
      draft.givenName ?? '',
      familyName: draft.familyName ?? '',
      company: draft.company,
      jobTitle: draft.jobTitle,
      phones: draft.phones ?? const [],
      emails: draft.emails ?? const [],
      addresses: draft.addresses ?? const [],
      birthday: draft.birthday,
      notes: draft.notes,
    );
  }

  @override
  Future<PhoneContact> update(String id, ContactDraft changes) async {
    await _control.enter(
      'contacts.update',
      arguments: {'id': id},
      of: PhoneAbility.contacts,
    );
    final index = all.indexWhere((contact) => contact.id == id);
    if (index < 0) throw const PhoneFailed('There is no such contact.');
    final old = all[index];
    final given = changes.givenName ?? old.givenName;
    final family = changes.familyName ?? old.familyName;
    final company = changes.company ?? old.company;
    return all[index] = PhoneContact(
      id: id,
      name: _name(given, family, company),
      givenName: given,
      familyName: family,
      company: company,
      jobTitle: changes.jobTitle ?? old.jobTitle,
      phones: changes.phones ?? old.phones,
      emails: changes.emails ?? old.emails,
      addresses: changes.addresses ?? old.addresses,
      birthday: changes.birthday ?? old.birthday,
      notes: changes.notes ?? old.notes,
    );
  }

  static String _name(String given, String family, String? company) {
    final name = '$given $family'.trim();
    return name.isEmpty ? company ?? '' : name;
  }

  static String _digits(String text) => text.replaceAll(RegExp(r'\D'), '');
}
