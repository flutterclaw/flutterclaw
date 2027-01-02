import 'package:fc_client/fc_client.dart';
import 'package:flutter/foundation.dart' show immutable;

import '../../../local/this_phone.dart';
import 'known_agent.dart';

/// Where a skill is from.
enum SkillOrigin {
  /// Comes with the app.
  app,

  /// The user or the agent has written it.
  own,

  /// Downloaded.
  internet,

  /// On another machine, which does not say.
  machine,
}

/// A skill, wherever its agent lives.
@immutable
final class Skill {
  const Skill({
    required this.id,
    required this.description,
    required this.isEnabled,
    this.isRevoked = false,
    this.origin = SkillOrigin.machine,
    this.isByAgent = false,
    this.emoji,
    this.version = '',
    this.source,
    this.files = const [],
    this.lacks = const [],
    this.unavailableReason,
    this.need,
    this.programs = const [],
    this.warnings = const [],
    this.useCount = 0,
    this.lastUsedAt,
  });

  Skill.here(SkillInfo info)
    : this(
        id: info.name,
        description: info.description,
        isEnabled: info.isEnabled,
        isRevoked: info.isRevoked,
        origin: switch (info.origin) {
          'bundled' => SkillOrigin.app,
          'hub' => SkillOrigin.internet,
          _ => SkillOrigin.own,
        },
        isByAgent: info.origin == 'agent',
        version: info.version,
        source: Uri.tryParse(info.sourceUrl ?? ''),
        files: info.files,
        unavailableReason: info.unavailableReason,
        need: info.need,
        programs: info.programs,
        warnings: info.warnings,
        useCount: info.useCount,
        lastUsedAt: info.lastUsedAt,
      );

  Skill.elsewhere(SkillSummary skill)
    : this(
        id: skill.id,
        description: skill.description ?? '',
        isEnabled: skill.isEnabled,
        emoji: skill.emoji,
        lacks: skill.missing,
      );

  /// Its name on its machine, such as `meeting-notes`.
  final String id;
  final String description;
  final bool isEnabled;

  /// It comes from a repository that is known for harmful skills, so it stays off.
  final bool isRevoked;
  final SkillOrigin origin;

  /// The agent has written it, not the user.
  final bool isByAgent;
  final String? emoji;
  final String version;
  final Uri? source;

  /// What belongs to it besides its instructions, such as programs.
  final List<String> files;

  /// What it needs and does not find on another machine.
  final List<SkillLack> lacks;

  /// What it needs and does not find on this phone.
  final SkillNeed? need;

  /// The same in the words of the runtime.
  final String? unavailableReason;

  /// The programs it says that it uses, see `SkillInfo.programs`.
  final List<List<String>> programs;

  /// What the check of a download has found, in the words of the runtime.
  final List<String> warnings;
  final int useCount;
  final DateTime? lastUsedAt;

  /// "Meeting notes": names of skills are written for programs.
  String get title => readableName(id);

  /// Off, because the check found something the user has to decide about.
  bool get needsLook => !isEnabled && warnings.isNotEmpty;

  bool get canEdit => origin == SkillOrigin.own;
}

extension SkillReadiness on SkillInfo {
  bool get isReady => isEnabled && unavailableReason == null;
}

/// "meeting-notes" is "Meeting notes".
String readableName(String id) {
  final text = id.split('/').last.replaceAll(RegExp('[-_]+'), ' ').trim();
  return text.isEmpty ? id : text[0].toUpperCase() + text.substring(1);
}

/// The skills of one agent, the same on this phone and on other machines.
sealed class SkillShelf {
  const SkillShelf();

  /// Null when the machine of [agent] has no skills.
  static SkillShelf? of(KnownAgent agent) {
    if (agent.home case final home?) return PhoneShelf(home, agent.id);
    final book = agent.machine.skills;
    return book == null || !agent.machine.info.value.can(Ability.skills)
        ? null
        : MachineShelf(
            book,
            agent.id,
            canSwitch: agent.machine.info.value.can(Ability.toggleSkills),
          );
  }

  bool get canSwitch;

  /// Whether a switch is about all agents of the machine, and not only this one.
  bool get isForAllAgents;

  Future<void> setEnabled(String skillId, {required bool enabled});

  /// The instructions in Markdown, without the lines for programs above them.
  /// Null when the machine keeps them to itself.
  Future<String?> read(String skillId);
}

/// Everything can be done with these.
final class PhoneShelf extends SkillShelf {
  const PhoneShelf(this.home, this.agentId);

  final PhoneAgents home;
  final String agentId;

  @override
  bool get canSwitch => true;

  @override
  bool get isForAllAgents => false;

  Future<List<Skill>> all() async => [
    for (final info in await home.skills(agentId)) Skill.here(info),
  ];

  @override
  Future<void> setEnabled(String skillId, {required bool enabled}) =>
      home.setSkillEnabled(agentId, skillId, enabled: enabled);

  @override
  Future<String> read(String skillId) async =>
      SkillText.parse(await readFile(skillId)).body;

  /// One of its files, or its instructions, exactly as the agent reads them.
  Future<String> readFile(String skillId, [String? file]) =>
      home.readSkill(agentId, skillId, file: file);

  @override
  bool operator ==(Object other) =>
      other is PhoneShelf && other.home == home && other.agentId == agentId;

  @override
  int get hashCode => Object.hash(home, agentId);
}

/// These can be read, and on some machines switched on and off.
final class MachineShelf extends SkillShelf {
  const MachineShelf(this.book, this.agentId, {required this.canSwitch});

  final SkillBook book;
  final String agentId;

  @override
  final bool canSwitch;

  @override
  bool get isForAllAgents => book.isForAllAgents;

  Live<List<SkillSummary>> get all => book.of(agentId);

  @override
  Future<void> setEnabled(String skillId, {required bool enabled}) =>
      book.setEnabled(agentId, skillId, enabled: enabled);

  @override
  Future<String?> read(String skillId) async {
    final text = await book.read(agentId, skillId);
    return text == null ? null : SkillText.parse(text).body;
  }

  @override
  bool operator ==(Object other) =>
      other is MachineShelf && other.book == book && other.agentId == agentId;

  @override
  int get hashCode => Object.hash(book, agentId);
}

/// The file of a skill: a few lines for programs, and the instructions.
@immutable
final class SkillText {
  const SkillText({required this.body, this.header = '', this.description});

  factory SkillText.parse(String text) {
    final plain = text.replaceAll('\r\n', '\n');
    final match = _header.firstMatch(plain);
    if (match == null) return SkillText(body: plain.trim());
    final header = match[1]!;
    return SkillText(
      header: header,
      body: plain.substring(match.end).trim(),
      description: _unquoted(_description.firstMatch(header)?[1]),
    );
  }

  static final RegExp _header = RegExp(r'^\s*---\n([\s\S]*?)\n---[^\S\n]*\n?');
  static final RegExp _description = RegExp(
    r'^description:[^\S\n]*(.*(?:\n[^\S\n]+.*)*)$',
    multiLine: true,
  );

  /// The lines between the dashes. Kept as they are, because they may say things
  /// this app does not know.
  final String header;
  final String body;
  final String? description;

  /// The whole file with another [description] and [body].
  String compose({
    required String name,
    required String description,
    required String body,
  }) {
    // Quoted, because a colon would end the value.
    final line = 'description: ${_quoted(description)}';
    final lines = header.isEmpty
        ? 'name: $name\n$line'
        : _description.hasMatch(header)
        ? header.replaceFirstMapped(_description, (_) => line)
        : '$header\n$line';
    return '---\n$lines\n---\n\n${body.trim()}\n';
  }

  static String _quoted(String text) {
    final line = text
        .trim()
        .replaceAll(RegExp(r'\s+'), ' ')
        .replaceAll(r'\', r'\\')
        .replaceAll('"', r'\"');
    return '"$line"';
  }

  static String? _unquoted(String? value) {
    final text = value?.trim().replaceAll(RegExp(r'\s*\n\s*'), ' ');
    if (text == null || text.isEmpty) return null;
    if (text.length > 1 && text.startsWith('"') && text.endsWith('"')) {
      return text
          .substring(1, text.length - 1)
          .replaceAllMapped(RegExp(r'\\(.)'), (match) => match[1]!);
    }
    if (text.length > 1 && text.startsWith("'") && text.endsWith("'")) {
      return text.substring(1, text.length - 1).replaceAll("''", "'");
    }
    return text;
  }
}
