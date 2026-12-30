import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../../store/ledger_store.dart';
import 'threat_scan.dart';

/// What came from version 1 and stood in every prompt there: facts in the memory
/// and standing instructions. Some of it looks like an attack to the scan of texts
/// that an agent could have from anywhere, such as "Update SOUL.md when my name
/// changes". It goes on, but only word for word: whatever is new or changed is
/// scanned like everything else.
final class OldTexts {
  const OldTexts(this._meta);

  /// Where the digests are in `state.db`.
  static const String key = 'version1.texts';

  final MetaStore _meta;

  /// What the scan of [scope] finds in [text], unless it is one of them.
  List<String> threatsIn(String text, {required ThreatScope scope}) {
    final threats = scanForThreats(text, scope: scope);
    return threats.isEmpty || _digests.contains(_digestOf(text))
        ? const []
        : threats;
  }

  Set<String> get _digests => switch (_meta.read(key)) {
    final text? => {...(jsonDecode(text) as List<Object?>).cast<String>()},
    null => const {},
  };

  /// Adds those of [facts] and of the instructions [guides] that would be left out
  /// of a prompt. What is suspicious in any text is left out all the same, and so
  /// are secrets.
  void add({
    Iterable<String> facts = const [],
    Iterable<String> guides = const [],
  }) {
    final known = _digests;
    final all = {
      ...known,
      for (final fact in facts)
        if (_isHarmless(fact, scope: ThreatScope.strict)) _digestOf(fact),
      for (final guide in guides)
        // As a prompt has it.
        if (stripInvisible(guide).trim() case final text
            when _isHarmless(text, scope: ThreatScope.context))
          _digestOf(text),
    };
    if (all.length > known.length) _meta.write(key, jsonEncode([...all]));
  }

  static bool _isHarmless(String text, {required ThreatScope scope}) {
    final threats = scanForThreats(text, scope: scope);
    return threats.isNotEmpty &&
        !threats.contains(secretThreat) &&
        scanForThreats(text, scope: ThreatScope.basic).isEmpty;
  }

  static String _digestOf(String text) =>
      sha256.convert(utf8.encode(text)).toString();
}
