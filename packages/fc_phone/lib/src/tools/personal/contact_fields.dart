import 'package:fc_core/fc_core.dart';

import '../../phone/personal.dart';
import '../phone_tool.dart';
import '../support/card.dart';
import '../support/output.dart';
import 'contact_words.dart';

/// A contact as a model reads it.
Map<String, Object?> contactJson(PhoneContact contact, {required bool isFull}) {
  List<Object?>? labeled(List<Labeled> values) => values.isEmpty
      ? null
      : [
          for (final value in values.take(20))
            withoutNulls({
              'value': cut(value.value, 300),
              'label': present(cut(value.label, 50)),
            }),
        ];
  return withoutNulls({
    'id': contact.id,
    'name': cut(contact.name, 200),
    'company': present(cut(contact.company, 200)),
    'phones': labeled(contact.phones),
    'emails': labeled(contact.emails),
    if (isFull) ...{
      'given_name': present(cut(contact.givenName, 200)),
      'family_name': present(cut(contact.familyName, 200)),
      'job_title': present(cut(contact.jobTitle, 200)),
      'addresses': labeled(contact.addresses),
      'birthday': contact.birthday,
      'notes': present(cut(contact.notes, 2000)),
    },
  });
}

/// The fields of the arguments. In a change an empty text removes a value.
ContactDraft contactDraft(Arguments args, {bool isChange = false}) {
  String? field(String name, [int max = 200]) =>
      args.text(name, max: max, mayBeEmpty: isChange);
  List<Labeled>? labeled(String name) {
    final list = args.list(name, max: 20);
    if (list == null) return null;
    return [
      for (final entry in list)
        switch (entry) {
          final String value when value.trim().isNotEmpty => Labeled(
            _limited(name, value),
          ),
          {'value': final String value} when value.trim().isNotEmpty => Labeled(
            _limited(name, value),
            switch (entry['label']) {
              final String label when label.trim().isNotEmpty => _limited(
                name,
                label,
              ),
              _ => null,
            },
          ),
          _ => throw PhoneToolError(
            'Each entry of "$name" needs a "value", and may have a "label".',
          ),
        },
    ];
  }

  final birthday = field('birthday', 10);
  if (birthday != null && birthday.isNotEmpty) _checkBirthday(birthday);
  return ContactDraft(
    givenName: field('given_name'),
    familyName: field('family_name'),
    company: field('company'),
    jobTitle: field('job_title'),
    phones: labeled('phones'),
    emails: labeled('emails'),
    addresses: labeled('addresses'),
    birthday: birthday,
    notes: field('notes', 4000),
  );
}

bool isEmptyDraft(ContactDraft draft) =>
    draft.givenName == null &&
    draft.familyName == null &&
    draft.company == null &&
    draft.jobTitle == null &&
    draft.phones == null &&
    draft.emails == null &&
    draft.addresses == null &&
    draft.birthday == null &&
    draft.notes == null;

/// What [draft] puts into a contact, and what [old] has there now.
List<String> contactLines(Phrases say, ContactDraft draft, PhoneContact? old) {
  String? all(List<Labeled>? values) => values
      ?.map(
        (entry) => switch (present(entry.label)) {
          null => oneLineOf(entry.value, 500),
          final label =>
            '${oneLineOf(entry.value, 500)} (${oneLineOf(label, 50)})',
        },
      )
      .join('\n');
  final fields = [
    (ContactPart.givenName, draft.givenName, old?.givenName),
    (ContactPart.familyName, draft.familyName, old?.familyName),
    (ContactPart.company, draft.company, old?.company),
    (ContactPart.jobTitle, draft.jobTitle, old?.jobTitle),
    (ContactPart.phone, all(draft.phones), all(old?.phones)),
    (ContactPart.email, all(draft.emails), all(old?.emails)),
    (ContactPart.address, all(draft.addresses), all(old?.addresses)),
    (ContactPart.birthday, draft.birthday, old?.birthday),
    (ContactPart.notes, draft.notes, old?.notes),
  ];
  return [
    for (final (field, next, before) in fields)
      if (old == null)
        ?detail(say, next, (text) => newField(say, field, text))
      else
        ...changed(say, next, before, changedField(say, field)),
  ];
}

String _limited(String name, String value) {
  if (value.length > 500) {
    throw PhoneToolError('An entry of "$name" is too long.');
  }
  return value.trim();
}

void _checkBirthday(String birthday) {
  final match = RegExp(r'^(\d{4}|-)-(\d{2})-(\d{2})$').firstMatch(birthday);
  if (match != null) {
    // A leap year stands in where there is no year, so that 29 February does.
    final year = match[1] == '-' ? 2000 : int.parse(match[1]!);
    final month = int.parse(match[2]!);
    final day = int.parse(match[3]!);
    final date = DateTime.utc(year, month, day);
    if (date.month == month && date.day == day) return;
  }
  throw const PhoneToolError(
    '"birthday" must be a date, as YYYY-MM-DD or --MM-DD without a year.',
  );
}
