import 'package:fc_hermes/fc_hermes.dart' show ContactField;
import 'package:fc_openclaw/fc_openclaw.dart';

import '../../consent/borrower.dart';
import '../../phone/personal.dart' show ContactDraft, Labeled, PhoneContact;
import '../lending_failure.dart';
import 'openclaw_desk.dart';

/// `contacts.*`.
final class OpenClawPeople {
  const OpenClawPeople(this._desk);

  final OpenClawDesk _desk;

  void offer(Offer offer) {
    offer(NodeOperations.contactsSearch, LentAction.searchContacts, _search);
    offer(NodeOperations.contactsAdd, LentAction.createContact, _add);
  }

  Future<List<Contact>> _search(
    ContactsQuery query,
    NodeInvocation invocation,
  ) {
    final text = query.query ?? '';
    if (text.length > 200) {
      throw const NodeCommandException.invalid('query is too long');
    }
    return _desk.pass(
      NodeArea.contacts,
      invocation,
      LentAction.searchContacts,
      (rules, _) async {
        final found = await _desk.phone.contacts.search(
          text,
          limit: query.limit,
        );
        return [
          for (final contact in found.take(query.limit))
            _shape(contact, rules.scope.contactFields),
        ];
      },
      detail: text.isEmpty ? null : text,
    );
  }

  Future<Contact> _add(NewContact contact, NodeInvocation invocation) {
    final NewContact(:givenName, :familyName, :organizationName) = contact;
    final names = [givenName, familyName, organizationName];
    final hasName = names.any((name) => name != null);
    for (final text in [
      ...names,
      contact.displayName,
      ...contact.phoneNumbers,
      ...contact.emails,
    ]) {
      _limited(text ?? '', 300);
    }
    if (contact.phoneNumbers.length + contact.emails.length > 20) {
      throw const NodeCommandException(
        'CONTACTS_INVALID',
        'at most 20 numbers and addresses',
      );
    }
    return _desk.pass(
      NodeArea.contacts,
      invocation,
      LentAction.createContact,
      (rules, cancel) async {
        final known = await _known(contact);
        cancel.throwIfCancelled();
        if (known != null) {
          // Whoever may only add contacts does not learn who is there.
          if (rules[LentAction.createContact.ability].look != Access.on) {
            return _given(contact, known.id);
          }
          return _shape(known, rules.scope.contactFields);
        }
        final created = await _desk.phone.contacts.create(
          ContactDraft(
            // The phone has no place for a name that is not taken apart.
            givenName: givenName ?? (hasName ? null : contact.displayName),
            familyName: familyName,
            company: organizationName,
            phones: _labeled(contact.phoneNumbers),
            emails: _labeled(contact.emails),
          ),
        );
        return _shape(created, {ContactField.phone, ContactField.email});
      },
      detail: cardLines([
        contact.displayName,
        [?givenName, ?familyName].join(' '),
        organizationName,
        ...contact.phoneNumbers,
        ...contact.emails,
      ]),
    );
  }

  /// Someone who has one of the numbers or addresses already.
  Future<PhoneContact?> _known(NewContact contact) async {
    final emails = {for (final email in contact.emails) email.toLowerCase()};
    final phones = {
      for (final phone in contact.phoneNumbers)
        if (_digits(phone).length >= 5) _digits(phone),
    };
    for (final text in [...phones, ...emails]) {
      final found = await _desk.phone.contacts.search(text, limit: 20);
      for (final contact in found) {
        if (contact.phones.any((p) => phones.contains(_digits(p.value))) ||
            contact.emails.any(
              (e) => emails.contains(e.value.trim().toLowerCase()),
            )) {
          return contact;
        }
      }
    }
    return null;
  }

  static String _digits(String number) =>
      number.replaceAll(RegExp('[^0-9]'), '');

  static List<Labeled>? _labeled(List<String> values) =>
      values.isEmpty ? null : [for (final value in values) Labeled(value)];

  static void _limited(String text, int most) {
    if (text.length > most) {
      throw NodeCommandException(
        'CONTACTS_INVALID',
        'a value has more than $most characters',
      );
    }
  }

  static Contact _given(NewContact contact, String id) => Contact(
    identifier: id,
    displayName:
        contact.displayName ??
        [?contact.givenName, ?contact.familyName].join(' '),
    givenName: contact.givenName ?? '',
    familyName: contact.familyName ?? '',
    organizationName: contact.organizationName ?? '',
    phoneNumbers: contact.phoneNumbers,
    emails: contact.emails,
  );

  static Contact _shape(PhoneContact contact, Set<ContactField> fields) =>
      Contact(
        identifier: contact.id,
        displayName: shortened(contact.name, 300),
        givenName: shortened(contact.givenName, 300),
        familyName: shortened(contact.familyName, 300),
        organizationName: shortened(contact.company ?? '', 300),
        phoneNumbers: [
          if (fields.contains(ContactField.phone))
            for (final phone in contact.phones.take(20))
              shortened(phone.value, 300),
        ],
        emails: [
          if (fields.contains(ContactField.email))
            for (final email in contact.emails.take(20))
              shortened(email.value, 300),
        ],
      );
}
