import 'dart:isolate';

import 'package:fc_phone/fc_phone.dart' show PhoneContact;
import 'package:flutter/services.dart';
import 'package:flutter_contacts/flutter_contacts.dart' as book;

import 'contact_mapping.dart';
import 'contact_search.dart';

/// The calls of flutter_contacts that the app makes.
abstract interface class ContactStore {
  /// The best [limit] contacts for [text], without birthday and notes. An empty
  /// text gives the first by name.
  Future<List<PhoneContact>> search(String text, {required int limit});

  Future<book.Contact?> one(String id, Set<book.ContactProperty> properties);

  /// Returns the id of the new contact.
  Future<String> create(book.Contact contact);

  /// Writes the properties that [contact] was read with.
  Future<void> update(book.Contact contact);
}

final class SystemContactStore implements ContactStore {
  const SystemContactStore();

  /// What a search looks at. Reading less keeps thousands of contacts quick.
  static const _searched = {
    book.ContactProperty.name,
    book.ContactProperty.phone,
    book.ContactProperty.email,
    book.ContactProperty.address,
    book.ContactProperty.organization,
  };

  /// Decoding and comparing thousands of contacts takes too long between two
  /// frames, so another isolate asks the plugin and returns only what it found.
  @override
  Future<List<PhoneContact>> search(String text, {required int limit}) {
    final token = RootIsolateToken.instance!;
    return Isolate.run(() async {
      BackgroundIsolateBinaryMessenger.ensureInitialized(token);
      final contacts = await book.FlutterContacts.getAll(
        properties: _searched,
        limit: text.trim().isEmpty ? limit : null,
      );
      return searchContacts(contacts.map(contactOf), text, limit: limit);
    });
  }

  @override
  Future<book.Contact?> one(String id, Set<book.ContactProperty> properties) =>
      book.FlutterContacts.get(id, properties: properties);

  @override
  Future<String> create(book.Contact contact) =>
      book.FlutterContacts.create(contact);

  @override
  Future<void> update(book.Contact contact) =>
      book.FlutterContacts.update(contact);
}
