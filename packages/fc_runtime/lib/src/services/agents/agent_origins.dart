import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';
import 'package:path/path.dart' as p;

import '../config/json_tree.dart';
import '../shared/atomic_file.dart';
import '../shared/threat_scan.dart';

/// Where an agent and some of its texts come from, in `origins.json` beside its
/// workspace. There it goes along into a backup, into the trash and back, and
/// nothing is lost with a damaged `state.db`.
///
/// The scan of texts that an agent could have from anywhere finds ordinary ones as
/// well, such as "Update SOUL.md when my name changes". Those that are known to come
/// from the user count all the same, but only word for word: whatever is new or
/// changed is scanned like everything else.
final class AgentOrigins {
  /// Of the agent whose directory is [_home].
  AgentOrigins(this._home);

  static const String fileName = 'origins.json';

  /// The directory of the agent in the data of version 1.
  static const String _folder = 'version1_folder';

  /// Who a text comes from, by its digest.
  static const String _texts = 'known_texts';
  static const String _version1 = 'version1';
  static const String _user = 'user';

  final String _home;
  late JsonMap _json =
      tryDecodeJsonObject(readRegularText(p.join(_home, fileName))) ?? const {};

  /// What the file says of an agent that was in [folder] of version 1. [facts]
  /// and the instructions [guide] had been in every prompt there.
  static JsonMap ofVersion1({
    required String folder,
    required Iterable<String> facts,
    required String guide,
  }) => {
    _folder: folder,
    _texts: _digestsOf(
      _ordinary(facts).followedBy(_ordinaryLines(guide)),
      _version1,
    ),
  };

  /// Whether it is known which texts of the agent are from version 1.
  bool get hasTexts => _json.object(_texts) != null;

  /// Notes [facts] and the instructions [guide], which had been in every prompt of
  /// version 1.
  void addOfVersion1(Iterable<String> facts, {String guide = ''}) =>
      _add(_ordinary(facts).followedBy(_ordinaryLines(guide)), _version1);

  /// The user has made the instructions [text] of [before]. Whatever they have
  /// written counts, as in the personality of the agent. A line that was there
  /// before can be from somebody else, and they may not have noticed it.
  void addOfUser(String text, {required String before}) {
    final lines = _linesOf(text);
    final old = _linesOf(before).toSet();
    final theirs = [
      for (final at in threatsInLines(lines).keys)
        if (!old.contains(lines[at])) lines[at],
    ];
    if (theirs.isNotEmpty) _add(theirs, _user);
  }

  /// What a prompt must not have of the entry [fact] of the memory.
  List<String> threatsIn(String fact) {
    final threats = scanForThreats(fact, scope: ThreatScope.strict);
    return threats.isEmpty || _isKnown(fact) ? const [] : threats;
  }

  /// The [lines] of the instructions that a prompt must not have, see
  /// [threatsByLine].
  Map<int, Set<String>> threatsInLines(List<String> lines) {
    const scope = ThreatScope.context;
    if (threatsByLine(lines, scope: scope).isEmpty) return const {};
    return threatsByLine(
      lines,
      scope: scope,
      known: {
        for (final (at, line) in lines.indexed)
          if (_isKnown(line.trim())) at,
      },
    );
  }

  /// Whether [folder] of version 1 stands for the workspace of this agent. No
  /// agent could reach the one of another there.
  bool wasIn(String folder) {
    // The only one of the first releases. Version 1 had copied it for the first of
    // several agents, and nobody knows any more which one that was.
    if (folder == 'workspace') return true;
    if (_json.text(_folder) case final own?) return own == folder;
    // 2.0.0 did not note it, and somebody else can have been there.
    final all = Directory(p.dirname(_home)).listSync(followLinks: false);
    return all.every(
      (other) => AgentOrigins(other.path)._json.text(_folder) != folder,
    );
  }

  bool _isKnown(String text) =>
      _json.object(_texts)?.containsKey(_digestOf(text)) ?? false;

  void _add(Iterable<String> texts, String from) {
    _json = mergePatch(_json, {_texts: _digestsOf(texts, from)});
    writeJsonAtomically(p.join(_home, fileName), _json);
  }

  static JsonMap _digestsOf(Iterable<String> texts, String from) => {
    for (final text in texts)
      // An empty line can stand in the middle of any sentence.
      if (text.isNotEmpty) _digestOf(text): from,
  };

  /// Those of [facts] that would be left out of a prompt without need. What is
  /// suspicious in any text is left out all the same, and so are secrets.
  static Iterable<String> _ordinary(Iterable<String> facts) =>
      facts.where((fact) {
        final threats = scanForThreats(fact, scope: ThreatScope.strict);
        return threats.isNotEmpty &&
            !threats.contains(secretThreat) &&
            scanForThreats(fact, scope: ThreatScope.basic).isEmpty;
      });

  /// The lines of [guide] of which the same is true.
  static Iterable<String> _ordinaryLines(String guide) {
    final lines = _linesOf(guide);
    final never = threatsByLine(lines, scope: ThreatScope.basic);
    return threatsByLine(
      lines,
      scope: ThreatScope.context,
    ).keys.where((at) => !never.containsKey(at)).map((at) => lines[at]);
  }

  /// As a prompt has them.
  static List<String> _linesOf(String text) => [
    for (final line in stripInvisible(text).split('\n')) line.trim(),
  ];

  static String _digestOf(String text) =>
      sha256.convert(utf8.encode(text)).toString();
}
