import 'package:fc_phone/fc_phone.dart';
import 'package:flutter/services.dart';
import 'package:flutter_contacts/flutter_contacts.dart' as book;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/device/personal/contact_mapping.dart';
import 'package:flutterclaw/device/personal/contact_search.dart';
import 'package:flutterclaw/device/personal/contact_store.dart';
import 'package:flutterclaw/device/personal/contacts.dart';

final class _Store implements ContactStore {
  final contacts = <String, book.Contact>{};
  final reads = <Set<book.ContactProperty>>[];
  Exception? error;
  Exception? readError;
  var _next = 0;

  String add(book.Contact contact) {
    final id = '${++_next}';
    contacts[id] = contact.copyWith(id: id);
    return id;
  }

  @override
  Future<List<PhoneContact>> search(String text, {required int limit}) async =>
      searchContacts(contacts.values.map(contactOf), text, limit: limit);

  @override
  Future<book.Contact?> one(
    String id,
    Set<book.ContactProperty> properties,
  ) async {
    reads.add(properties);
    if (readError case final error?) throw error;
    return contacts[id];
  }

  @override
  Future<String> create(book.Contact contact) async => add(contact);

  @override
  Future<void> update(book.Contact contact) async {
    if (error case final error?) throw error;
    contacts[contact.id!] = contact;
  }
}

book.Contact _person(String first, String last, {String? number}) =>
    book.Contact(
      name: book.Name(first: first, last: last),
      phones: [if (number != null) book.Phone(number: number)],
    );

void main() {
  late _Store store;

  setUp(() => store = _Store());

  DeviceContacts contacts({bool android = true}) => DeviceContacts(
    store: store,
    isAndroid: android,
    abilities: {PhoneAbility.contacts},
  );

  test('the start of a name comes before the rest', () async {
    store
      ..add(_person('Ana', 'Marquez'))
      ..add(_person('Mara', 'Lopez'))
      ..add(_person('José', 'Álvarez', number: '+54 9 11 5555-1234'));
    final found = await contacts().search('mar');
    expect(found.map((c) => c.name), ['Mara Lopez', 'Ana Marquez']);
    expect((await contacts().search('alvarez')).single.name, 'José Álvarez');
    expect(
      (await contacts().search('011 5555 1234')).single.name,
      'José Álvarez',
    );
  });

  test('numbers match however they are written', () {
    expect(numberMatches('555-1234', '+1 (650) 555 1234'), isTrue);
    expect(numberMatches('+44 20 7946 0958', '020 7946 0958'), isTrue);
    expect(numberMatches('12', '5551234'), isFalse);
    expect(numberMatches('Ana 1234', '5551234'), isFalse);
  });

  test('iOS neither reads nor writes notes', () async {
    await expectLater(
      contacts(android: false)
          .create(const ContactDraft(givenName: 'A', notes: 'n')),
      throwsA(isA<PhoneUnavailable>()),
    );
    store.add(_person('Ana', 'Paz'));
    await contacts(android: false).search('a');
    expect(store.reads.single, isNot(contains(book.ContactProperty.note)));
  });

  test('a change replaces lists and keeps the rest', () async {
    final id = store.add(
      const book.Contact(
        name: book.Name(first: 'Ana', last: 'Paz'),
        phones: [book.Phone(number: '111')],
        emails: [book.Email(address: 'a@example.org')],
      ),
    );
    final changed = await contacts().update(
      id,
      const ContactDraft(
        phones: [Labeled('222', 'work'), Labeled('333', 'Boat')],
        birthday: '--02-29',
      ),
    );
    expect(changed.phones.map((p) => (p.value, p.label)), [
      ('222', 'work'),
      ('333', 'Boat'),
    ]);
    expect(changed.emails.single.value, 'a@example.org');
    expect(changed.birthday, '--02-29');
    expect(changed.name, 'Ana Paz');
  });

  test('what was written is no failure when it cannot be read back', () async {
    store.readError = PlatformException(code: 'flutter_contacts_error');
    final created = await contacts().create(
      const ContactDraft(givenName: 'Ana', phones: [Labeled('111')]),
    );
    expect(store.contacts.keys, [created.id]);
    expect((created.name, created.phones.single.value), ('Ana', '111'));
  });

  test('a birthday that no calendar has is refused', () {
    expect(() => parseBirthday('2027-02-29'), throwsA(isA<PhoneFailed>()));
    expect(() => parseBirthday('March'), throwsA(isA<PhoneFailed>()));
  });

  test('errors and missing contacts', () async {
    await expectLater(
      contacts().update('9', const ContactDraft(givenName: 'x')),
      throwsA(isA<PhoneFailed>()),
    );
    final id = store.add(_person('A', 'B'));
    store.error = PlatformException(code: 'read_only_contact');
    await expectLater(
      contacts().update(id, const ContactDraft(givenName: 'x')),
      throwsA(isA<PhoneFailed>()),
    );
    await expectLater(
      contacts().create(const ContactDraft()),
      throwsA(isA<PhoneFailed>()),
    );
    expect(await contacts().read(' '), isNull);
  });
}
