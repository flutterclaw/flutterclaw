import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' show PlatformDispatcher;

import 'package:fc_core/fc_core.dart' show Phrases;
import 'package:flutter/services.dart'
    show AssetBundle, AssetManifest, rootBundle;
import 'package:logging/logging.dart';

import '../words/phone_formats.dart';

final Logger _log = Logger('host.phrases');

/// What agents, messengers and the gateway say to people, in the language of
/// the app. Only the translation that is needed is in memory.
final class PhonePhrases {
  PhonePhrases({
    required this._locale,
    this._is24Hours = _clockOfPhone,
    AssetBundle? bundle,
  }) : _bundle = bundle ?? rootBundle;

  /// The present language, as `Words.localeName` has it.
  final String Function() _locale;
  final bool Function() _is24Hours;
  final AssetBundle _bundle;

  /// English until the first [review] has ended.
  Phrases get value => _value;
  Phrases _value = const Phrases();

  /// Called whenever [value] has become another one.
  void Function()? onChanged;

  (String, bool)? _wanted;
  Future<void> _loading = Future.value();

  static bool _clockOfPhone() =>
      PlatformDispatcher.instance.alwaysUse24HourFormat;

  /// Looks at the language and at the clock again. Completes when [value] fits
  /// them.
  Future<void> review() {
    final wanted = (_locale(), _is24Hours());
    if (wanted == _wanted) return _loading;
    _wanted = wanted;
    return _loading = _load(wanted);
  }

  Future<void> _load((String, bool) wanted) async {
    final (locale, is24Hours) = wanted;
    try {
      final formats = await PhoneFormats.of(locale, is24Hours: is24Hours);
      final translations = await _translations(locale);
      // The user went on to another one.
      if (wanted != _wanted) return;
      _value = Phrases(
        language: locale.replaceAll('_', '-'),
        translations: translations,
        formats: formats,
      );
      onChanged?.call();
    } on Exception catch (error, stack) {
      if (wanted == _wanted) _wanted = null;
      _log.severe('No phrases for $locale: $error', null, stack);
    }
  }

  Future<Map<String, String>> _translations(String locale) async {
    final language = locale.split('_').first;
    if (language == 'en') return const {};
    final path = 'lib/words/phrases/$language.json';
    final all = await AssetManifest.loadFromAssetBundle(_bundle);
    if (!all.listAssets().contains(path)) return const {};
    final bytes = await _bundle.load(path);
    final json = jsonDecode(utf8.decode(Uint8List.sublistView(bytes)));
    return (json as Map<String, Object?>).cast<String, String>();
  }
}
