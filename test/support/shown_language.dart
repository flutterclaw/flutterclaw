import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart' show Phrases;
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/words/phone_formats.dart';
import 'package:flutterclaw/words/words.dart';
import 'package:intl/intl.dart' show DateFormat;

/// The language of the pictures. English, unless the environment variable
/// `FC_LANGUAGE` names another one:
///
///     FC_LANGUAGE=de flutter test test/features/chat/pictures_test.dart
///
/// The pictures are then in `build/shots/de`. What people have written stays as
/// it is in the sample world.
final String shownLanguage = Platform.environment['FC_LANGUAGE'] ?? 'en';

/// The words of the pictures, for a test that looks for what it wants to tap.
final Words shownWords = lookupWords(Locale(shownLanguage));

/// What agents, tools and the gateway say in the pictures.
Phrases get shownPhrases => _phrases;
Phrases _phrases = const Phrases();

bool? _has24Hours;

/// [english], or what [inOthers] says when the pictures are in another
/// language: for a sample that quotes the app in words of its own.
String shownText(String english, String Function(Phrases say) inOthers) =>
    shownLanguage == 'en' ? english : inOthers(_phrases);

/// Reads what the packages say in [shownLanguage], before any test.
Future<void> loadShownLanguage() async {
  if (shownLanguage == 'en') return;
  final file = File('lib/words/phrases/$shownLanguage.json');
  final all = jsonDecode(await file.readAsString()) as Map<String, Object?>;
  // Before the formats there are no names of months for the language.
  await PhoneFormats.of(shownLanguage, is24Hours: true);
  final has24Hours = !DateFormat.jm(shownLanguage).pattern!.contains('a');
  _has24Hours = has24Hours;
  _phrases = Phrases(
    language: shownLanguage,
    translations: all.cast(),
    formats: await PhoneFormats.of(shownLanguage, is24Hours: has24Hours),
  );
}

/// Makes the system of [tester] speak the language of the pictures.
void useShownLanguage(WidgetTester tester) {
  if (_has24Hours case final has24Hours?) {
    tester.platformDispatcher
      ..localesTestValue = [Locale(shownLanguage)]
      ..alwaysUse24HourFormatTestValue = has24Hours;
  }
}
