import 'package:fc_phone/fc_phone.dart';
import 'package:flutter/services.dart';
import 'package:flutter_contacts/flutter_contacts.dart' as book;

import '../permissions/guard.dart';
import 'contact_mapping.dart';
import 'contact_store.dart';

/// The address book of the phone, over flutter_contacts.
///
/// iOS gives notes only to apps with an entitlement that this one does not
/// have, so there they are neither read nor written.
final class DeviceContacts implements AddressBook {
  const DeviceContacts({
    required this._store,
    required this._isAndroid,
    required this._abilities,
  });

  final ContactStore _store;
  final bool _isAndroid;
  final Set<PhoneAbility> _abilities;

  /// All that the contract carries.
  Set<book.ContactProperty> get _whole => {
    book.ContactProperty.name,
    book.ContactProperty.phone,
    book.ContactProperty.email,
    book.ContactProperty.address,
    book.ContactProperty.organization,
    book.ContactProperty.event,
    if (_isAndroid) book.ContactProperty.note,
  };

  @override
  Future<List<PhoneContact>> search(String text, {int limit = 10}) =>
      _run('search the contacts', () async {
        if (limit <= 0) return [];
        final best = await _store.search(text, limit: limit);
        // Birthday and notes are read only for those that are returned.
        return Future.wait([
          for (final contact in best) _readBack(contact.id, contact),
        ]);
      });

  @override
  Future<PhoneContact?> read(String id) => _run('read the contact', () async {
    if (id.trim().isEmpty) return null;
    final contact = await _store.one(id, _whole);
    return contact == null ? null : contactOf(contact);
  });

  @override
  Future<PhoneContact> create(ContactDraft draft) =>
      _run('create the contact', () async {
        _checkNotes(draft);
        final contact = _apply(draft, const book.Contact());
        if (contact.name == null &&
            contact.organizations.isEmpty &&
            contact.phones.isEmpty &&
            contact.emails.isEmpty) {
          throw const PhoneFailed(
            'A contact needs a name, a company, a number or an e-mail address.',
          );
        }
        final id = await _store.create(contact);
        return _readBack(id, contactOf(contact.copyWith(id: id)));
      });

  @override
  Future<PhoneContact> update(String id, ContactDraft changes) =>
      _run('change the contact', () async {
        _checkNotes(changes);
        final present = id.trim().isEmpty ? null : await _store.one(id, _whole);
        if (present == null) {
          throw const PhoneFailed('That contact does not exist any more.');
        }
        final next = _apply(changes, present);
        await _store.update(next);
        return _readBack(id, contactOf(next));
      });

  /// How the contact is stored now, or [known] when that cannot be read. Never
  /// fails: after a change it would look as if nothing had been changed, and
  /// the contact would be created twice.
  Future<PhoneContact> _readBack(String id, PhoneContact known) async {
    try {
      final stored = await _store.one(id, _whole);
      return stored == null ? known : contactOf(stored);
    } on Exception {
      return known;
    }
  }

  void _checkNotes(ContactDraft draft) {
    if (draft.notes == null || _isAndroid) return;
    throw const PhoneUnavailable(
      Obstacle.unsupported,
      'iOS does not let the app write the notes of a contact. Leave the notes '
      'out.',
    );
  }

  book.Contact _apply(ContactDraft draft, book.Contact contact) {
    var next = contact;
    if (draft.givenName != null || draft.familyName != null) {
      final name = contact.name ?? const book.Name();
      next = next.copyWith(
        name: name.copyWith(first: draft.givenName, last: draft.familyName),
      );
    }
    if (draft.company != null || draft.jobTitle != null) {
      final first =
          contact.organizations.firstOrNull ?? const book.Organization();
      final organization = first.copyWith(
        name: draft.company,
        jobTitle: draft.jobTitle,
      );
      final isEmpty =
          (organization.name ?? '').isEmpty &&
          (organization.jobTitle ?? '').isEmpty;
      next = next.copyWith(
        organizations: [
          if (!isEmpty) organization,
          ...contact.organizations.skip(1),
        ],
      );
    }
    if (draft.phones case final phones?) {
      next = next.copyWith(phones: phonesOf(phones, contact.phones));
    }
    if (draft.emails case final emails?) {
      next = next.copyWith(emails: emailsOf(emails, contact.emails));
    }
    if (draft.addresses case final addresses?) {
      next = next.copyWith(
        addresses: addressesOf(addresses, contact.addresses),
      );
    }
    if (draft.birthday case final birthday?) {
      next = next.copyWith(
        events: [
          for (final event in contact.events)
            if (event.label.label != book.EventLabel.birthday) event,
          if (birthday.trim().isNotEmpty) parseBirthday(birthday),
        ],
      );
    }
    if (draft.notes case final notes?) {
      next = next.copyWith(
        notes: notes.isEmpty ? const [] : [book.Note(note: notes)],
      );
    }
    return next;
  }

  Future<T> _run<T>(String what, Future<T> Function() call) =>
      guard(what, () async {
        requireAbility(_abilities, PhoneAbility.contacts);
        try {
          return await call();
        } on PlatformException catch (error) {
          if (error.code == 'read_only_contact') {
            throw const PhoneFailed('That contact can only be read.');
          }
          rethrow;
        }
      });
}
