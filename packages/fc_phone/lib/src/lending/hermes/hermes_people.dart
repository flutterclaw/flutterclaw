import 'dart:math';

import 'package:fc_hermes/fc_hermes.dart';

import '../../consent/borrower.dart';
import '../../consent/lending_request.dart';
import '../../phone/personal.dart';
import '../coarse_place.dart';
import '../lending_failure.dart';
import 'hermes_capabilities.dart';

/// Contacts, and where the user is.
final class HermesPeople {
  const HermesPeople(this._desk);

  final HermesDesk _desk;

  Future<DeviceData> locate(HermesCall call) => _desk.gate.pass(
    LendingRequest(borrower: call.borrower, action: LentAction.locate),
    (rules, _) async {
      final isPrecise = rules.scope.isPlacePrecise;
      final place = await _desk.phone.locator.current(isPrecise: isPrecise);
      final measuredAt = _desk.zone.dateTime(place.measuredAt);
      if (isPrecise) {
        return LocationData(
          latitude: place.latitude,
          longitude: place.longitude,
          accuracyMetres: place.accuracyMeters,
          measuredAt: measuredAt,
          altitudeMetres: place.altitudeMeters,
        );
      }
      final coarse = coarsePlace(place.latitude, place.longitude);
      return LocationData(
        latitude: coarse.latitude,
        longitude: coarse.longitude,
        accuracyMetres: max(place.accuracyMeters, coarseMeters),
        measuredAt: measuredAt,
      );
    },
    cancel: call.cancel,
    begin: call.begin,
  );

  Future<DeviceData> search(SearchContacts operation, HermesCall call) {
    final query = limitedText(operation.query.trim(), 'query', 200);
    if (query.isEmpty) {
      throw const LendingFailure(
        'Search for a name, an email address or a phone number.',
      );
    }
    return _desk.gate.pass(
      LendingRequest(
        borrower: call.borrower,
        action: LentAction.searchContacts,
        detail: query,
      ),
      (rules, _) async {
        final fields = rules.scope.contactFields
            .intersection(call.sharing.contactFields)
            .intersection(operation.fields ?? ContactField.values.toSet());
        final limit = operation.limit.clamp(1, 10);
        final found = await _desk.phone.contacts.search(query, limit: limit);
        return ContactsData([
          for (final contact in found.take(limit)) _item(contact, fields),
        ]);
      },
      cancel: call.cancel,
      begin: call.begin,
    );
  }

  static ContactItem _item(PhoneContact contact, Set<ContactField> fields) {
    List<String> values(ContactField field, List<Labeled> values) => [
      if (fields.contains(field))
        for (final value in values.take(20)) shortened(value.value, 500),
    ];
    return ContactItem(
      name: shortened(contact.name, 300),
      phones: values(ContactField.phone, contact.phones),
      emails: values(ContactField.email, contact.emails),
      addresses: values(ContactField.address, contact.addresses),
      birthday: fields.contains(ContactField.birthday)
          ? contact.birthday
          : null,
    );
  }
}
