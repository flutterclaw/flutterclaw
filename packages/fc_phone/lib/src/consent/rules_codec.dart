import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart' show ContactField, HealthMetric;

import '../phone/ability.dart';
import 'borrower.dart';
import 'lending_rules.dart';

/// The form in which [rules] are stored.
String encodeRules(LendingRules rules) => jsonEncode({
  'abilities': {
    for (final MapEntry(key: ability, value: access) in rules.abilities.entries)
      ability.name: [access.look.name, access.change.name],
  },
  'scope': {
    'calendars': ?rules.scope.calendarIds?.toList(),
    'contact_fields': [for (final f in rules.scope.contactFields) f.name],
    'health': [for (final m in rules.scope.healthMetrics) m.wireName],
    'precise_place': rules.scope.isPlacePrecise,
  },
});

/// Whatever cannot be read allows nothing: an ability this version does not
/// know, an unknown word, or a text that is no JSON at all.
LendingRules decodeRules(String text) {
  const nothing = LendingRules(
    scope: LendingScope(
      calendarIds: {},
      contactFields: {},
      isPlacePrecise: false,
    ),
  );
  final json = tryDecodeJsonObject(text);
  final scope = json?.object('scope');
  if (json == null || scope == null) return nothing;
  final abilities = json.object('abilities') ?? const {};
  return LendingRules(
    abilities: {
      for (final MapEntry(key: name, value: stored) in abilities.entries)
        if (PhoneAbility.values.asNameMap()[name] case final ability?)
          if (stored case [final Object? look, final Object? change])
            ability: AbilityAccess(
              look: _access(look),
              change: _access(change),
            ),
    },
    scope: LendingScope(
      calendarIds: scope.containsKey('calendars')
          ? scope.strings('calendars').toSet()
          : null,
      contactFields: {
        for (final name in scope.strings('contact_fields'))
          ?ContactField.values.asNameMap()[name],
      },
      healthMetrics: {
        for (final name in scope.strings('health')) ?HealthMetric.byName(name),
      },
      isPlacePrecise: scope.flag('precise_place'),
    ),
  );
}

Access _access(Object? name) =>
    name is String ? Access.values.asNameMap()[name] ?? Access.off : Access.off;
