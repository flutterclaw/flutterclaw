import 'package:fc_core/fc_core.dart' show Phrases;

import '../support/card.dart' show FieldWords;

/// What a contact consists of, in the order of a card.
enum ContactPart {
  givenName,
  familyName,
  company,
  jobTitle,
  phone,
  email,
  address,
  birthday,
  notes,
}

/// Such as `Company: Acme`.
String newField(Phrases say, ContactPart field, String text) {
  final value = {'text': text};
  return switch (field) {
    ContactPart.givenName => say('First name: {text}', value),
    ContactPart.familyName => say('Last name: {text}', value),
    ContactPart.company => say('Company: {text}', value),
    ContactPart.jobTitle => say('Job title: {text}', value),
    ContactPart.phone => say('Phone: {text}', value),
    ContactPart.email => say('E-mail: {text}', value),
    ContactPart.address => say('Address: {text}', value),
    ContactPart.birthday => say('Birthday: {text}', value),
    ContactPart.notes => say('Notes: {text}', value),
  };
}

/// How the change of a [field] is said.
FieldWords changedField(Phrases say, ContactPart field) => switch (field) {
  ContactPart.givenName => (
    isRemoved: say('First name: removed'),
    becomes: (text) => say('First name, new: {text}', {'text': text}),
    was: (text) => say('First name, until now: {text}', {'text': text}),
  ),
  ContactPart.familyName => (
    isRemoved: say('Last name: removed'),
    becomes: (text) => say('Last name, new: {text}', {'text': text}),
    was: (text) => say('Last name, until now: {text}', {'text': text}),
  ),
  ContactPart.company => (
    isRemoved: say('Company: removed'),
    becomes: (text) => say('Company, new: {text}', {'text': text}),
    was: (text) => say('Company, until now: {text}', {'text': text}),
  ),
  ContactPart.jobTitle => (
    isRemoved: say('Job title: removed'),
    becomes: (text) => say('Job title, new: {text}', {'text': text}),
    was: (text) => say('Job title, until now: {text}', {'text': text}),
  ),
  ContactPart.phone => (
    isRemoved: say('Phone: removed'),
    becomes: (text) => say('Phone, new: {text}', {'text': text}),
    was: (text) => say('Phone, until now: {text}', {'text': text}),
  ),
  ContactPart.email => (
    isRemoved: say('E-mail: removed'),
    becomes: (text) => say('E-mail, new: {text}', {'text': text}),
    was: (text) => say('E-mail, until now: {text}', {'text': text}),
  ),
  ContactPart.address => (
    isRemoved: say('Address: removed'),
    becomes: (text) => say('Address, new: {text}', {'text': text}),
    was: (text) => say('Address, until now: {text}', {'text': text}),
  ),
  ContactPart.birthday => (
    isRemoved: say('Birthday: removed'),
    becomes: (text) => say('Birthday, new: {text}', {'text': text}),
    was: (text) => say('Birthday, until now: {text}', {'text': text}),
  ),
  ContactPart.notes => notesWords(say),
};

/// The same for the notes of anything.
FieldWords notesWords(Phrases say) => (
  isRemoved: say('Notes: removed'),
  becomes: (text) => say('Notes, new: {text}', {'text': text}),
  was: (text) => say('Notes, until now: {text}', {'text': text}),
);
